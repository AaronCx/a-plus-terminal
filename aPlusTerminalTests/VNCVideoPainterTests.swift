#if MESHYY
import CoreVideo
import Metal
import RemoteCore
import XCTest
@testable import aPlusTerminal

// MARK: - Pictures made here

/// Brightness and colour of one pixel, as bytes.
struct VideoTexel: Equatable {
    var y: UInt8
    var cb: UInt8 = 128
    var cr: UInt8 = 128
}

/// A video picture as a decoder would hand it over. `strips`: how many rows
/// each shows. `padding`: how many rows and columns more each buffer has,
/// filled with `outside`, which must never be seen.
func makeVideoPicture(
    width: Int, strips: [Int], padding: (columns: Int, rows: Int) = (0, 0),
    outside: VideoTexel = VideoTexel(y: 255, cb: 0, cr: 255), matrix: RemoteVideoPicture.Matrix = .itu709,
    fullRange: Bool = true, timeStamp: UInt32 = 0, arrivalTime: TimeInterval = 0,
    hostTime: RemoteVideoPicture.HostTime? = nil,
    texel: (_ x: Int, _ y: Int) -> VideoTexel
) throws -> RemoteVideoPicture {
    let format = fullRange ? kCVPixelFormatType_444YpCbCr8BiPlanarFullRange
        : kCVPixelFormatType_444YpCbCr8BiPlanarVideoRange
    var firstRow = 0
    let made = try strips.map { rows -> RemoteVideoPicture.Strip in
        var buffer: CVPixelBuffer?
        let attributes = [kCVPixelBufferIOSurfacePropertiesKey: [:], kCVPixelBufferMetalCompatibilityKey: true] as CFDictionary
        CVPixelBufferCreate(nil, width + padding.columns, rows + padding.rows, format, attributes, &buffer)
        let pixels = try XCTUnwrap(buffer)
        CVPixelBufferLockBaseAddress(pixels, [])
        defer { CVPixelBufferUnlockBaseAddress(pixels, []) }
        for row in 0..<rows + padding.rows {
            let y = try XCTUnwrap(CVPixelBufferGetBaseAddressOfPlane(pixels, 0))
                .advanced(by: row * CVPixelBufferGetBytesPerRowOfPlane(pixels, 0)).assumingMemoryBound(to: UInt8.self)
            let c = try XCTUnwrap(CVPixelBufferGetBaseAddressOfPlane(pixels, 1))
                .advanced(by: row * CVPixelBufferGetBytesPerRowOfPlane(pixels, 1)).assumingMemoryBound(to: UInt8.self)
            for column in 0..<width + padding.columns {
                let value = row < rows && column < width ? texel(column, firstRow + row) : outside
                y[column] = value.y
                c[column * 2] = value.cb
                c[column * 2 + 1] = value.cr
            }
        }
        defer { firstRow += rows }
        return RemoteVideoPicture.Strip(pixels: pixels, firstRow: firstRow, rowCount: rows)
    }
    return try XCTUnwrap(RemoteVideoPicture(pixelWidth: width, pixelHeight: strips.reduce(0, +), strips: made,
                                            matrix: matrix, timeStamp: timeStamp, arrivalTime: arrivalTime, hostTime: hostTime))
}

/// One colour all over. `host`: when the host took it, by its own clock.
func makeVideoPicture(_ width: Int, _ height: Int, y: UInt8, timeStamp: UInt32 = 0,
                      arrivalTime: TimeInterval = 0, host: TimeInterval? = nil) throws -> RemoteVideoPicture {
    try makeVideoPicture(width: width, strips: [height], timeStamp: timeStamp, arrivalTime: arrivalTime,
                         hostTime: host.map { .init(stream: 1, seconds: $0) }) { _, _ in
        VideoTexel(y: y)
    }
}

// MARK: - The colour numbers

final class VNCVideoColourTests: XCTestCase {
    private func rgb(_ colour: VNCVideoColour, _ y: Float, _ cb: Float, _ cr: Float) -> [Float] {
        let value = SIMD4(y / 255, cb / 255, cr / 255, 1)
        return [colour.red, colour.green, colour.blue].map { ($0 * value).sum() * 255 }
    }

    private func check(_ found: [Float], _ wanted: [Float], _ label: String, line: UInt = #line) {
        for (one, other) in zip(found, wanted) { XCTAssertEqual(one, other, accuracy: 0.75, label, line: line) }
    }

    /// Black, white and the three primaries, whose brightness and colour
    /// follow from the weights each recommendation names.
    func testPrimariesInEveryMatrixAndRange() {
        let weights: [(RemoteVideoPicture.Matrix, Float, Float)] = [
            (.itu601, 0.299, 0.114), (.itu709, 0.2126, 0.0722), (.itu2020, 0.2627, 0.0593),
        ]
        for (matrix, kr, kb) in weights {
            for full in [true, false] {
                let colour = VNCVideoColour(matrix, fullRange: full)
                for wanted: [Float] in [[0, 0, 0], [1, 1, 1], [1, 0, 0], [0, 1, 0], [0, 0, 1], [0.2, 0.5, 0.9]] {
                    let y = kr * wanted[0] + (1 - kr - kb) * wanted[1] + kb * wanted[2]
                    let cb = (wanted[2] - y) / (2 * (1 - kb))
                    let cr = (wanted[0] - y) / (2 * (1 - kr))
                    let bytes = full ? (y * 255, cb * 255 + 128, cr * 255 + 128)
                        : (y * 219 + 16, cb * 224 + 128, cr * 224 + 128)
                    check(rgb(colour, bytes.0, bytes.1, bytes.2), wanted.map { $0 * 255 }, "\(matrix) \(full) \(wanted)")
                }
            }
        }
    }
}

// MARK: - The drawing

@MainActor
final class VNCVideoPainterTests: XCTestCase {
    private struct Drawn {
        let width: Int
        let height: Int
        let bytes: [UInt8]

        /// Red, green, blue.
        subscript(x: Int, y: Int) -> [Int] {
            let at = (y * width + x) * 4
            return [Int(bytes[at + 2]), Int(bytes[at + 1]), Int(bytes[at])]
        }
    }

    private func painter() throws -> (VNCMetalContext, VNCVideoPainter) {
        guard let metal = VNCMetalContext.shared else { throw XCTSkip("no Metal device here") }
        return (metal, try XCTUnwrap(VNCVideoPainter.shared, "the shader compiles"))
    }

    private func draw(_ picture: RemoteVideoPicture, _ placement: VNCVideoPlacement) throws -> Drawn {
        let (metal, painter) = try painter()
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: VNCVideoPainter.pixelFormat, width: placement.paneWidth, height: placement.paneHeight,
            mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        let target = try XCTUnwrap(metal.device.makeTexture(descriptor: descriptor))
        let commands = try XCTUnwrap(metal.commandQueue.makeCommandBuffer())
        XCTAssertTrue(painter.draw(picture, at: placement, into: target, with: commands))
        commands.commit()
        return Drawn(width: target.width, height: target.height, bytes: try readBack(target, metal: metal))
    }

    /// The whole picture over the whole pane.
    private func draw(_ picture: RemoteVideoPicture, width: Int, height: Int) throws -> Drawn {
        let pane = CGSize(width: width, height: height)
        return try draw(picture, VNCVideoPlacement(pane: pane, picture: CGRect(origin: .zero, size: pane), scale: 1))
    }

    private func assert(_ found: [Int], _ wanted: [Int], within tolerance: Int = 1, _ label: String,
                        line: UInt = #line) {
        for (one, other) in zip(found, wanted) where abs(one - other) > tolerance {
            return XCTFail("\(label): \(found), not \(wanted)", line: line)
        }
    }

    /// Colours through the GPU, against known numbers of the 709 matrix and
    /// of the two ranges.
    func testColours() throws {
        let cases: [(VideoTexel, RemoteVideoPicture.Matrix, Bool, [Int])] = [
            (VideoTexel(y: 0), .itu709, true, [0, 0, 0]),
            (VideoTexel(y: 255), .itu709, true, [255, 255, 255]),
            (VideoTexel(y: 100), .itu709, true, [100, 100, 100]),
            (VideoTexel(y: 16), .itu709, false, [0, 0, 0]),
            (VideoTexel(y: 235), .itu709, false, [255, 255, 255]),
            (VideoTexel(y: 63, cb: 102, cr: 240), .itu709, false, [255, 0, 0]),
            (VideoTexel(y: 54, cb: 99, cr: 255), .itu709, true, [254, 0, 0]),
            (VideoTexel(y: 76, cb: 85, cr: 255), .itu601, true, [254, 0, 0]),
            (VideoTexel(y: 67, cb: 92, cr: 255), .itu2020, true, [254, 0, 0]),
        ]
        for (texel, matrix, full, wanted) in cases {
            let picture = try makeVideoPicture(width: 16, strips: [8], matrix: matrix, fullRange: full) { _, _ in texel }
            let drawn = try draw(picture, width: 16, height: 8)
            assert(drawn[7, 3], wanted, within: 2, "\(texel) \(matrix) full \(full)")
        }
    }

    /// One to one, nothing is filtered: every pixel is the picture's own,
    /// also the last row of one strip and the first of the next, and nothing
    /// of the buffers' padding shows.
    func testOneToOneIsACopy() throws {
        let value: (Int, Int) -> Int = { x, y in (x * 37 + y * 101) % 256 }
        let picture = try makeVideoPicture(width: 50, strips: [16, 16, 16, 9], padding: (14, 7)) { x, y in
            VideoTexel(y: UInt8(value(x, y)))
        }
        let drawn = try draw(picture, width: 50, height: 57)
        for y in 0..<57 { for x in 0..<50 {
            let wanted = value(x, y)
            assert(drawn[x, y], [wanted, wanted, wanted], "(\(x), \(y))")
        } }
    }

    /// The mean over the area each pixel covers, worked out here with plain
    /// arithmetic, against the shader: across strips, at every size a phone
    /// shows a Mac's picture in, with padding that would be seen at once.
    func testShrunkEveryPixelIsTheMeanOfItsArea() throws {
        let value: (Int, Int) -> Double = { x, y in Double((x * 53 + y * 29 + x * y) % 256) }
        for (width, strips) in [(64, [24, 24, 13]), (64, [61]), (63, [16, 16, 16, 13])] {
            let height = strips.reduce(0, +)
            let picture = try makeVideoPicture(width: width, strips: strips, padding: (16, 3)) { x, y in
                VideoTexel(y: UInt8(value(x, y)))
            }
            for ratio in [0.5, 0.6, 0.697, 0.75, 0.9, 0.31] {
                let outWidth = Int(Double(width) * ratio), outHeight = Int(Double(height) * ratio)
                let drawn = try draw(picture, width: outWidth, height: outHeight)
                for y in 0..<outHeight { for x in 0..<outWidth {
                    let rows = (Double(y) * Double(height) / Double(outHeight), Double(y + 1) * Double(height) / Double(outHeight))
                    let columns = (Double(x) * Double(width) / Double(outWidth), Double(x + 1) * Double(width) / Double(outWidth))
                    var sum = 0.0, area = 0.0
                    for row in Int(rows.0)..<min(height, Int(rows.1.rounded(.up))) {
                        let tall = min(rows.1, Double(row + 1)) - max(rows.0, Double(row))
                        for column in Int(columns.0)..<min(width, Int(columns.1.rounded(.up))) {
                            let part = tall * (min(columns.1, Double(column + 1)) - max(columns.0, Double(column)))
                            sum += part * value(column, row)
                            area += part
                        }
                    }
                    let wanted = Int((sum / area).rounded())
                    assert(drawn[x, y], [wanted, wanted, wanted], within: 2, "\(strips) at \(ratio), (\(x), \(y))")
                } }
            }
        }
    }

    /// The same picture in one piece and in strips is the same drawing, at
    /// every size and place: no seam.
    func testStripsLeaveNoSeam() throws {
        let texel: (Int, Int) -> VideoTexel = { x, y in
            VideoTexel(y: UInt8((x * 5 + y * 3) % 256), cb: UInt8((x + y * 2) % 256), cr: UInt8((200 + x * 2 + y) % 256))
        }
        let whole = try makeVideoPicture(width: 80, strips: [56], texel: texel)
        let cut = try makeVideoPicture(width: 80, strips: [16, 16, 16, 8], padding: (16, 8), texel: texel)
        for place in [CGRect(x: 0, y: 0, width: 80, height: 56), CGRect(x: 0, y: 0, width: 48, height: 34),
                      CGRect(x: 3, y: 9, width: 56, height: 39), CGRect(x: -70, y: -31, width: 211, height: 148),
                      CGRect(x: -900, y: -700, width: 1600, height: 1120)] {
            let placement = VNCVideoPlacement(pane: CGSize(width: 90, height: 60), picture: place, scale: 1)
            let one = try draw(whole, placement), other = try draw(cut, placement)
            for (index, pair) in zip(one.bytes, other.bytes).enumerated() where abs(Int(pair.0) - Int(pair.1)) > 1 {
                XCTFail("\(place): byte \(index) of row \(index / 360): \(pair.0) in one piece, \(pair.1) in strips")
                break
            }
        }
    }

    /// Enlarged, neighbours blend, and the edges are the picture's own.
    func testEnlargedIsSmoothAndTheEdgesAreClean() throws {
        let picture = try makeVideoPicture(width: 8, strips: [4, 4], padding: (8, 4)) { x, _ in VideoTexel(y: UInt8(x * 20)) }
        let drawn = try draw(picture, width: 32, height: 32)
        for y in 0..<32 {
            assert(drawn[0, y], [0, 0, 0], "left edge, row \(y)")
            assert(drawn[31, y], [140, 140, 140], "right edge, row \(y)")
            // Pixel 6's middle is at texel 1.625: an eighth past the middle
            // of texel 1.
            assert(drawn[6, y], [22, 22, 22], within: 2, "between, row \(y)")
        }
    }

    /// Around the picture the pane is black, and the picture is where it was
    /// put.
    func testThePlaceInThePane() throws {
        let picture = try makeVideoPicture(40, 20, y: 200)
        let placement = VNCVideoPlacement(pane: CGSize(width: 30, height: 30),
                                          picture: CGRect(x: 0, y: 7.4, width: 30, height: 15), scale: 2)
        XCTAssertEqual(placement.paneWidth, 60)
        XCTAssertEqual(placement.picture, CGRect(x: 0, y: 15, width: 60, height: 30), "on whole pixels")
        let drawn = try draw(picture, placement)
        assert(drawn[30, 14], [0, 0, 0], within: 0, "above")
        assert(drawn[30, 15], [200, 200, 200], "its first row")
        assert(drawn[30, 44], [200, 200, 200], "its last row")
        assert(drawn[30, 45], [0, 0, 0], within: 0, "below")
    }

    /// Thin strokes at the sizes a phone shows a Mac in keep the same weight
    /// wherever they fall. The control is one bilinear sample for each pixel.
    func testThinStrokesKeepTheirWeight() throws {
        // Black strokes two texels wide on white, 21 apart.
        let picture = try makeVideoPicture(width: 1260, strips: [16]) { x, _ in VideoTexel(y: x % 21 < 2 ? 0 : 255) }
        for ratio in [0.5, 0.6, 0.697] {
            let width = Int(1260 * ratio)
            let drawn = try draw(picture, width: width, height: 16)
            func spread(_ ink: (Int) -> Double) -> Double {
                let strokes = (0..<58).map { stroke -> Double in
                    let middle = (Double(stroke * 21) + 21 + 1) * ratio
                    return (Int(middle) - 4...Int(middle) + 4).reduce(0) { $0 + ink($1) }
                }
                return (strokes.max()! - strokes.min()!) / (strokes.reduce(0, +) / Double(strokes.count))
            }
            let ours = spread { 255 - Double(drawn[$0, 8][0]) }
            let bilinear = spread { x in
                let at = (Double(x) + 0.5) / ratio - 0.5
                let one = Int(at.rounded(.down)), part = at - at.rounded(.down)
                func ink(_ column: Int) -> Double { column % 21 < 2 ? 255 : 0 }
                return ink(one) * (1 - part) + ink(one + 1) * part
            }
            XCTAssertLessThan(ours, 0.03, "at \(ratio)")
            if ratio != 0.5 { XCTAssertGreaterThan(bilinear, 0.08, "the control, at \(ratio)") }
        }
    }
}
#endif
