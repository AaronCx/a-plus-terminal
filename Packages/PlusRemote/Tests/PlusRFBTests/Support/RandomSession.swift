import RemoteCore
@testable import PlusRFB

/// A session made from a seed: the messages a server could send after
/// ServerInit, with every encoding this build reads, rectangles that overlap
/// in every way, copies of what earlier rectangles of the same update wrote,
/// changes of size in the middle of an update, pointer shapes, clipboard
/// texts, and the messages that are read and dropped.
///
/// Tight, with its JPEG rectangles, joins the mix with its decoder.
struct RandomSession {
    let format: DecoderTestCase.NamedFormat
    let choice: RFBPixelFormatChoice
    let width: Int
    let height: Int
    /// One element for each message.
    private(set) var messages: [[UInt8]] = []

    var bytes: [UInt8] { messages.flatMap { $0 } }

    init(seed: UInt64) {
        var generator = SplitMix64(seed: seed)
        let index = generator.below(3)
        format = DecoderTestCase.clientFormats[index]
        choice = [.bits32, .bits16, .bits8][index]
        // Now and then wider than one ZRLE tile.
        width = 1 + generator.below(generator.below(12) == 0 ? 80 : 28)
        height = 1 + generator.below(generator.below(24) == 0 ? 70 : 18)
        var size = (width: width, height: height)
        let stream = ZRLEStream(generator.below(2) == 0 ? .deflate(level: 6) : .stored)
        let format = self.format.reference
        for _ in 0..<(1 + generator.below(4)) {
            if generator.below(6) == 0 { messages.append([2]) }
            if generator.below(6) == 0 {
                messages.append(ServerBytes.cutText((0..<generator.below(20)).map { _ in UInt8(generator.below(256)) }))
            }
            if generator.below(8) == 0 {
                let colours = generator.below(5)
                messages.append([1, 0, 0, 0] + u16(colours) + [UInt8](repeating: 0x11, count: 6 * colours))
            }
            var rectangles: [Encoded] = []
            for _ in 0..<generator.below(7) {
                if generator.below(14) == 0 {
                    size = (width: 1 + generator.below(40), height: 1 + generator.below(24))
                    rectangles.append(TestEncoders.rectangle(x: 0, y: 0, width: size.width, height: size.height,
                                                             encoding: RFBNumbers.PseudoEncoding.desktopSize, Encoded()))
                    continue
                }
                if generator.below(14) == 0 {
                    let side = generator.below(5)
                    let image = TestImage.noise(width: side, height: side, format: format, using: &generator)
                    let mask = (0..<((side + 7) / 8 * side)).map { _ in UInt8(generator.below(256)) }
                    rectangles.append(TestEncoders.rectangle(
                        x: generator.below(6), y: generator.below(6), width: side, height: side,
                        encoding: RFBNumbers.PseudoEncoding.cursor,
                        Encoded(bytes: side == 0 ? [] : TestEncoders.raw(image, format: format).bytes + mask)))
                    continue
                }
                // Also rectangles of no width or no height.
                let w = generator.below(size.width + 1)
                let h = generator.below(size.height + 1)
                let x = generator.below(size.width - w + 1)
                let y = generator.below(size.height - h + 1)
                let image = TestImage.desktop(width: w, height: h, format: format, colours: 1 + generator.below(6),
                                              using: &generator)
                let data: Encoded
                let encoding: Int32
                switch generator.below(4) {
                case 0:
                    (encoding, data) = (RFBNumbers.Encoding.raw, TestEncoders.raw(image, format: format))
                case 1:
                    (encoding, data) = (RFBNumbers.Encoding.copyRect,
                                        TestEncoders.copyRect(sourceX: generator.below(size.width - w + 1),
                                                              sourceY: generator.below(size.height - h + 1)))
                case 2:
                    (encoding, data) = (RFBNumbers.Encoding.hextile,
                                        TestEncoders.hextile(image, format: format, style: .mixed, using: &generator))
                default:
                    (encoding, data) = (RFBNumbers.Encoding.zrle,
                                        TestEncoders.zrle(image, format: format, on: stream, using: &generator))
                }
                rectangles.append(TestEncoders.rectangle(x: x, y: y, width: w, height: h, encoding: encoding, data))
            }
            if generator.below(3) == 0 {
                // A placeholder count, and a LastRect where the update ends.
                let body = rectangles.flatMap { $0.bytes }
                messages.append([0, 0, 0xff, 0xff] + body + rectHeader(0, 0, 0, 0, RFBNumbers.PseudoEncoding.lastRect))
            } else {
                messages.append(TestEncoders.update(rectangles).bytes)
            }
        }
    }

    /// What the notes' own decoder makes of the session: the screen after
    /// each whole update, the sizes, the shapes and the texts.
    struct Expected {
        var pictures: [[UInt32]] = []
        var sizes: [RemotePixelSize] = []
        var rectangles: [[Int]] = []
        var cursors: [ReferenceDecoder.Cursor?] = []
        var texts: [String] = []
    }

    func expected() -> Expected? {
        var decoder = ReferenceDecoder(width: width, height: height, format: format.reference,
                                       pixels: [UInt32](repeating: 0xff00_0000, count: width * height))
        var expected = Expected()
        for message in messages {
            do {
                try decoder.decode(message)
            } catch {
                return nil
            }
            if message.first == RFBNumbers.ServerMessageType.framebufferUpdate {
                expected.pictures.append(decoder.pixels)
                expected.sizes.append(RemotePixelSize(width: decoder.width, height: decoder.height))
            }
        }
        expected.rectangles = decoder.rectangles
        expected.cursors = decoder.cursors
        expected.texts = decoder.cutTexts.map { text in
            var scalars = String.UnicodeScalarView()
            scalars.append(contentsOf: text.map { Unicode.Scalar($0) })
            return String(scalars)
        }
        return expected
    }
}
