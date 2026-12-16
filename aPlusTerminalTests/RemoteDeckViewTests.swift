import CoreGraphics
import RemoteCore
import UIKit
import XCTest
@testable import aPlusTerminal

/// The drawn keyboard's view (`RemoteDeckView`), real and in a window of the
/// test host, laid out for the iPhone Duo's pane: what it draws, what it adds
/// for a press, what VoiceOver finds, what it does while nothing can be
/// sent, when it leaves its window, and which of its two parts a point
/// hits. Its touches cannot be made here; its input is `RemoteDeckInput`,
/// whose tests are I1 to I24. Group V.
@MainActor
final class RemoteDeckViewTests: XCTestCase {
    private var window: UIWindow?
    private var bench: DeckBench?

    override func tearDown() async throws {
        window?.isHidden = true
        window = nil
        bench?.close()
        bench = nil
        try await super.tearDown()
    }

    /// A deck in the lower pane of a window the Duo's size, on a session.
    private func deck(live: Bool = true) throws -> (view: RemoteDeckView, bench: DeckBench) {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene, "the test host's scene")
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 669, height: 951)
        window.rootViewController = UIViewController()
        window.isHidden = false
        self.window = window
        let view = RemoteDeckView(frame: CGRect(x: 0, y: 951 - 455.5, width: 669, height: 455.5))
        window.rootViewController?.view.addSubview(view)
        let bench = DeckBench(view: view)
        self.bench = bench
        if !live {
            bench.session.setControlEnabled(false)
            bench.sync()
        }
        view.layoutIfNeeded()
        return (view, bench)
    }

    /// The caps as they are drawn, in the order of the keys.
    private func caps(of view: RemoteDeckView) -> [RemoteDeckCapView] {
        view.subviews.flatMap { $0.subviews.compactMap { $0 as? RemoteDeckCapView } }
    }

    private func elements(of view: RemoteDeckView) -> [NSObject] {
        (view.accessibilityElements ?? []).compactMap { $0 as? NSObject }
    }

    private func element(_ id: String, of view: RemoteDeckView) -> UIAccessibilityElement? {
        elements(of: view).compactMap { $0 as? UIAccessibilityElement }.first { $0.accessibilityIdentifier == id }
    }

    private func viewCount(_ view: UIView) -> Int {
        1 + view.subviews.reduce(0) { $0 + viewCount($1) }
    }

    private func layerCount(_ layer: CALayer) -> Int {
        1 + (layer.sublayers ?? []).reduce(0) { $0 + layerCount($1) }
    }

    /// V1. Laid out for the Duo: 78 caps, each on whole pixels, inside its
    /// cell, and within a pixel of the cap the layout gives it. The trackpad
    /// is where the layout puts it.
    func testV1TheCapsAreOnWholePixelsInsideTheirCells() throws {
        let (view, bench) = try deck()
        let scale = view.traitCollection.displayScale
        XCTAssertGreaterThanOrEqual(scale, 2, "a Retina simulator")
        let drawn = caps(of: view)
        XCTAssertEqual(drawn.count, 78)
        XCTAssertEqual(drawn.count, bench.input.places.count)
        for (index, cap) in drawn.enumerated() {
            let place = bench.input.places[index]
            let name = bench.input.keys[index].id
            let frame = cap.frame
            for edge in [frame.minX, frame.minY, frame.maxX, frame.maxY] {
                XCTAssertEqual(edge * scale, (edge * scale).rounded(), accuracy: 1e-6, "\(name): \(frame)")
            }
            XCTAssertTrue(place.cell.insetBy(dx: -0.01, dy: -0.01).contains(frame), "\(name): \(frame) in \(place.cell)")
            XCTAssertEqual(frame.minX, place.cap.minX, accuracy: 1 / scale, name)
            XCTAssertEqual(frame.maxY, place.cap.maxY, accuracy: 1 / scale, name)
        }
        XCTAssertEqual(view.trackpad.frame, DeckBench.duo.trackpad)
        XCTAssertEqual(view.trackpad.frame, CGRect(x: 6, y: 288, width: 657, height: 133.5))
    }

    /// V2. A press adds no view and no layer, and changes that cap only: its
    /// look and its fill. Nothing is drawn outside a cap.
    func testV2APressAddsNothingAndChangesOnlyItsCap() throws {
        let (view, bench) = try deck()
        let drawn = caps(of: view)
        let views = viewCount(view)
        let layers = layerCount(view.layer)
        let looks = drawn.map(\.look)
        let fills = drawn.map(\.backgroundColor)
        let g = bench.index("g")

        bench.down("g", 1)
        XCTAssertEqual(viewCount(view), views, "no view")
        XCTAssertEqual(layerCount(view.layer), layers, "no layer")
        XCTAssertEqual(drawn[g].look?.pressed, true)
        XCTAssertNotEqual(drawn[g].backgroundColor, fills[g], "the cap under the finger")
        for index in drawn.indices where index != g {
            XCTAssertEqual(drawn[index].look, looks[index], bench.input.keys[index].id)
            XCTAssertEqual(drawn[index].backgroundColor, fills[index], bench.input.keys[index].id)
        }
        bench.up(1)
        XCTAssertEqual(viewCount(view), views)
        XCTAssertEqual(layerCount(view.layer), layers)
        XCTAssertEqual(drawn[g].look, looks[g], "back as it was")
        XCTAssertTrue(drawn.allSatisfy { $0.clipsToBounds == false && $0.superview?.bounds.contains($0.frame) == true })
    }

    /// V3. VoiceOver: 78 elements and the trackpad; the same objects after a
    /// modifier changed; labels, values and traits; one activation, and
    /// "Lock".
    func testV3OneElementPerCapThenTheTrackpad() throws {
        let (view, bench) = try deck()
        let before = elements(of: view)
        XCTAssertEqual(before.count, 79)
        XCTAssertTrue(before.last === view.trackpad)
        XCTAssertEqual(view.accessibilityIdentifier, "monitor.deck")
        XCTAssertEqual(view.accessibilityLabel, "Keyboard")

        let a = try XCTUnwrap(element("monitor.deck.key.a", of: view))
        XCTAssertEqual(a.accessibilityLabel, "A")
        XCTAssertEqual(a.accessibilityTraits, .keyboardKey)
        XCTAssertNil(a.accessibilityValue)
        XCTAssertEqual(a.accessibilityFrameInContainerSpace, bench.input.places[bench.index("a")].cell)
        XCTAssertEqual(element("monitor.deck.key.comma", of: view)?.accessibilityLabel, "Comma")
        XCTAssertEqual(element("monitor.deck.key.leftBracket", of: view)?.accessibilityLabel, "Left Bracket")
        XCTAssertEqual(element("monitor.deck.shortcut.copy", of: view)?.accessibilityLabel, "Copy")

        let command = try XCTUnwrap(element("monitor.deck.key.leftCommand", of: view))
        XCTAssertEqual(command.accessibilityLabel, "Left Command")
        XCTAssertEqual(command.accessibilityValue, "off")
        XCTAssertEqual(command.accessibilityCustomActions?.map(\.name), ["Lock"])
        bench.tap("leftCommand")
        XCTAssertEqual(command.accessibilityValue, "on for the next key")
        XCTAssertTrue(command.accessibilityTraits.contains(.selected))
        let after = elements(of: view)
        XCTAssertEqual(after.count, before.count)
        XCTAssertTrue(zip(before, after).allSatisfy { $0 === $1 }, "the same objects: VoiceOver keeps its place")

        // One activation of a key is a press and a release; the armed ⌘ takes it.
        _ = bench.take()
        XCTAssertTrue(a.accessibilityActivate())
        XCTAssertEqual(bench.take(), "Super_L↓ a↓ a↑ Super_L↑")
        XCTAssertEqual(command.accessibilityValue, "off")

        // "Lock".
        let lock = try XCTUnwrap(command.accessibilityCustomActions?.first)
        XCTAssertEqual(lock.actionHandler?(lock), true)
        XCTAssertEqual(command.accessibilityValue, "locked")
        XCTAssertEqual(bench.state(.command), .locked)

        let capsLock = try XCTUnwrap(element("monitor.deck.key.capsLock", of: view))
        XCTAssertEqual(capsLock.accessibilityValue, "off")
        XCTAssertTrue(capsLock.accessibilityActivate())
        XCTAssertEqual(capsLock.accessibilityValue, "on")
        XCTAssertTrue(capsLock.accessibilityTraits.contains(.selected))
        let rowSwitch = try XCTUnwrap(element("monitor.deck.key.rowSwitch", of: view))
        XCTAssertEqual(rowSwitch.accessibilityValue, "off")
        XCTAssertTrue(rowSwitch.accessibilityActivate())
        XCTAssertEqual(rowSwitch.accessibilityValue, "on", "F1 to F12 show")
        XCTAssertTrue(elements(of: view).elementsEqual(after) { $0 === $1 }, "both pages: the same objects")
        XCTAssertEqual(element("monitor.deck.key.f1", of: view)?.accessibilityLabel, "F1")

        // fn held: the keys it changes are called by what they are then.
        bench.down("fn", 3)
        XCTAssertEqual(element("monitor.deck.key.left", of: view)?.accessibilityLabel, "Home")
        bench.run(0.35)
        bench.up(3)
        XCTAssertEqual(element("monitor.deck.key.left", of: view)?.accessibilityLabel, "Left Arrow")
    }

    /// V4. Not live (view-only): the caps are dimmed, every element is not
    /// enabled, the trackpad is no element and takes no touch, and a press
    /// sends nothing.
    func testV4NotLiveEverythingIsDimmedAndDead() throws {
        let (view, bench) = try deck(live: false)
        let all = elements(of: view)
        XCTAssertEqual(all.count, 78, "no trackpad")
        XCTAssertFalse(all.contains { $0 === view.trackpad })
        XCTAssertTrue(all.allSatisfy { $0.accessibilityTraits.contains(.notEnabled) })
        XCTAssertFalse(view.trackpad.isUserInteractionEnabled)
        XCTAssertFalse(view.trackpad.isAccessibilityElement)
        let middle = CGPoint(x: view.trackpad.frame.midX, y: view.trackpad.frame.midY)
        XCTAssertFalse(view.hitTest(middle, with: nil) === view.trackpad, "the trackpad takes no touch")
        XCTAssertEqual(caps(of: view).first?.superview?.alpha ?? 0, 0.4, accuracy: 0.001)
        bench.tap("a")
        bench.tap("leftCommand")
        XCTAssertEqual(bench.take(), "")
        XCTAssertEqual(bench.haptics, [])

        bench.session.setControlEnabled(true)
        bench.sync()
        XCTAssertEqual(elements(of: view).count, 79, "live again: the trackpad is back")
        XCTAssertTrue(view.trackpad.isUserInteractionEnabled)
        XCTAssertEqual(caps(of: view).first?.superview?.alpha ?? 0, 1, accuracy: 0.001)
    }

    /// V5. Taken out of its window while keys are held: their ups, once,
    /// keys before modifiers; nothing at a late lift and nothing repeats.
    func testV5TakenOutOfItsWindowWithKeysHeld() throws {
        let (view, bench) = try deck()
        bench.down("leftShift", 1)
        bench.run(0.35)
        bench.down("a", 2)
        bench.down("fn", 3)
        XCTAssertEqual(bench.take(), "Shift_L↓ A↓")
        view.removeFromSuperview()
        XCTAssertEqual(bench.take(), "A↑ Shift_L↑")
        bench.input.lifted([1, 2, 3])
        bench.run(2)
        XCTAssertEqual(bench.take(), "", "nothing at the late lift, and nothing repeats")
        XCTAssertEqual(bench.session.modifierStates, [:], "nothing armed")
    }

    /// V6. A point on the trackpad hits the trackpad; a point on a cap, or in
    /// the gap above the trackpad, hits the deck. The trackpad's tap reaches
    /// the backend as a click from the trackpad.
    func testV6TheTrackpadAndTheKeysEachHitTheirOwn() throws {
        let (view, bench) = try deck()
        let pad = view.trackpad.frame
        XCTAssertTrue(view.hitTest(CGPoint(x: pad.midX, y: pad.midY), with: nil) === view.trackpad)
        XCTAssertTrue(view.hitTest(bench.middle("g"), with: nil) === view)
        XCTAssertTrue(view.hitTest(CGPoint(x: pad.midX, y: pad.minY - 2), with: nil) === view, "the gap is the deck's")

        _ = bench.take()
        let finger = view.convert(CGPoint(x: pad.midX, y: pad.midY), to: nil)
        view.trackpad.touchesChanged(to: [1: finger], at: 10)
        view.trackpad.touchesChanged(to: [1: finger], at: 10.04)
        view.trackpad.touchesChanged(to: [:], at: 10.08)
        let line = bench.take()
        XCTAssertTrue(line.contains("P[L]"), line)
        XCTAssertTrue(DeckBench.downAfter(bench.all).buttons.isEmpty, "a click, not a held button: \(line)")
        XCTAssertTrue(bench.session.pointerMovedByTrackpad, "the session knows the trackpad clicked")
    }

    /// V7 (review finding, 2026-12-16). Every legend fits its cap, measured
    /// with the cap's own labels, fonts and frames: both pages, both kinds
    /// of host, and what fn shows. On the Duo's pane, and at the narrowest
    /// key unit the layout takes (`RemoteDeckLayout.minimumUnit`), which the
    /// Debug seam reaches on CI's iPhones. A legend that does not fit is cut
    /// ("F1–…"). On the Duo nothing needs to shrink below 70 percent.
    func testV7EveryLegendFitsOnTheDuoAndAtTheNarrowestUnit() throws {
        let insets = RemoteDeckInsets(bottom: 34)
        let narrowest = try XCTUnwrap(RemoteDeckLayout(pane: CGSize(width: 389, height: 455.5), insets: insets))
        XCTAssertEqual(narrowest.unit, RemoteDeckLayout.minimumUnit, accuracy: 0.01)
        XCTAssertNil(RemoteDeckLayout(pane: CGSize(width: 388, height: 455.5), insets: insets), "the narrowest")
        var measured = 0
        var smallest: (scale: CGFloat, legend: String) = (1, "")
        for (layout, pane) in [(DeckBench.duo, "the Duo"), (narrowest, "389 points")] {
            for pc in [false, true] {
                for page in [RemoteDeckTopRow.shortcuts, .function] {
                    let input = RemoteDeckInput()
                    input.model = RemoteDeckInput.Model(layout: layout, pc: pc, live: true, topRow: page)
                    for (key, place) in zip(input.keys, input.places) {
                        for face in [key.face, key.fnFace].compactMap({ $0 }) {
                            let cap = RemoteDeckCapView(frame: place.cap)
                            cap.unit = layout.unit
                            cap.look = RemoteDeckInput.Look(face: face, label: key.label)
                            cap.layoutIfNeeded()
                            for label in cap.subviews.compactMap({ $0 as? UILabel }) {
                                guard let text = label.text, !text.isEmpty, let font = label.font else { continue }
                                let width = (text as NSString).size(withAttributes: [.font: font]).width
                                let room = label.bounds.width
                                let scale = min(1, room / width)
                                measured += 1
                                if scale < smallest.scale { smallest = (scale, "\(text) on \(pane)") }
                                let what = "\(key.id) \"\(text)\" on \(pane), pc \(pc): needs \(width), has \(room)"
                                XCTAssertLessThanOrEqual(width * label.minimumScaleFactor, room + 0.01, "cut: \(what)")
                                if layout == DeckBench.duo {
                                    XCTAssertLessThanOrEqual(width * 0.7, room + 0.01, "smaller than before: \(what)")
                                }
                            }
                            for image in cap.subviews.compactMap({ $0 as? UIImageView }) {
                                let size = image.image?.size ?? .zero
                                XCTAssertLessThanOrEqual(size.width, image.bounds.width, "\(key.id) on \(pane)")
                            }
                        }
                    }
                }
            }
        }
        XCTAssertGreaterThan(measured, 300, "the legends were measured")
        print("V7: \(measured) legends; the smallest share of its size: \(smallest)")
    }
}
