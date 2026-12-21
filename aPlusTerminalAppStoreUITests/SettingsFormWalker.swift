import XCTest

// Compiled into BOTH UI test targets (project.yml): the App Store test and its
// beta mirror must walk the form identically, or the mirror proves nothing.

/// Scrolls a Settings Form top to bottom, snapshotting every element on each
/// page. A Form is lazy — rows off screen are not in the accessibility tree —
/// so one query at the top would miss most of it.
///
/// Each step is a held drag of under half the screen, not a swipe: a swipe's
/// momentum can carry the form past rows that then never appear in any
/// snapshot. A held drag has no momentum, so consecutive pages overlap, and
/// the walk checks they do — a gap fails the test instead of passing silently.
struct SettingsFormWalker {
    let app: XCUIApplication

    struct Page {
        /// Every label, identifier, value, title and placeholder on the page.
        var texts: [String]
        /// Labels of the rows inside the form only (no nav or tab bar, which
        /// are on every page) — what the overlap and bottom checks compare.
        var rows: Set<String>
        var meshyyHits: [String] { texts.filter { $0.localizedCaseInsensitiveContains("meshyy") } }
    }

    func walk(maxDrags: Int = 40) throws -> [Page] {
        let form = app.collectionViews.firstMatch.exists ? app.collectionViews.firstMatch : app.tables.firstMatch
        XCTAssertTrue(form.waitForExistence(timeout: 5), "Settings form present")
        return try Self.collectPages(from: page(of: form), maxDrags: maxDrags) {
            // Near the leading edge (labels, not toggles), 40% of the form's
            // height — well under the visible area between the bars.
            let start = form.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.75))
            let end = form.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.35))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.3)
            return try page(of: form)
        }
    }

    enum WalkError: Error, Equatable, CustomStringConvertible {
        case gap(previous: Set<String>, next: Set<String>)
        case unconfirmedBottom(maxDrags: Int)

        var description: String {
            switch self {
            case let .gap(previous, next):
                return "Settings scrolled past rows unseen. No row shared between \(previous.sorted()) and \(next.sorted())"
            case let .unconfirmedBottom(maxDrags):
                return "Settings did not confirm the bottom after \(maxDrags) drags"
            }
        }
    }

    static func collectPages(from first: Page, maxDrags: Int, drag: () throws -> Page) throws -> [Page] {
        var pages = [first]
        var previousRows = first.rows
        var wasStationary = false
        for _ in 0..<maxDrags {
            let next = try drag()
            guard !next.rows.isDisjoint(with: previousRows) else {
                throw WalkError.gap(previous: previousRows, next: next.rows)
            }
            // A drag can miss mid-form. Confirm with a second consecutive
            // stationary drag, counting both against the same budget. Keep
            // every snapshot because values can change under the same labels.
            pages.append(next)
            let stationary = next.rows == previousRows
            if stationary && wasStationary { return pages }
            wasStationary = stationary
            previousRows = next.rows
        }
        throw WalkError.unconfirmedBottom(maxDrags: maxDrags)
    }

    /// One accessibility snapshot of the whole app — every element of every
    /// type, in one round trip, so the strings are compared in-process.
    private func page(of form: XCUIElement) throws -> Page {
        var texts: [String] = []
        func visit(_ element: XCUIElementSnapshot) {
            let candidates: [Any?] = [element.label, element.identifier, element.value,
                                      element.title, element.placeholderValue]
            for case let value? in candidates {
                let text = (value as? String) ?? String(describing: value)
                if !text.isEmpty { texts.append(text) }
            }
            element.children.forEach(visit)
        }
        visit(try app.snapshot())

        var rows: Set<String> = []
        func visitRows(_ element: XCUIElementSnapshot) {
            if !element.label.isEmpty { rows.insert(element.label) }
            element.children.forEach(visitRows)
        }
        visitRows(try form.snapshot())
        return Page(texts: texts, rows: rows)
    }
}
