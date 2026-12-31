import XCTest
@testable import aPlusTerminal

/// The rules for picking text out of a terminal, on screens laid out as Claude
/// Code, tmux and shells do it. All text on them is invented.
final class TerminalTextTests: XCTestCase {
    /// A screen as a person sees it, one string a row.
    private struct Screen {
        let rows: [String]
        let text: TerminalText
        private let cells: [[TerminalText.Cell]]

        /// `wrapped` are the rows that the terminal wrapped the one above into.
        /// Cells right of a row's text were never written to, or hold blanks if
        /// `filled`: tmux does the one or the other.
        init(_ picture: String, columns: Int = 80, filled: Bool = false, wrapped: Set<Int> = [], scrollback: Int = 0) {
            let rows = picture.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            let cells = rows.map { row in
                var cells: [TerminalText.Cell] = []
                for character in row {
                    cells.append(.init(character: character))
                    if Self.isWide(character) { cells.append(.init(character: "\0", isRightHalf: true)) }
                }
                precondition(cells.count <= columns, "\(cells.count) columns: \(row)")
                return cells + Array(repeating: .init(character: filled ? " " : "\0"), count: columns - cells.count)
            }
            self.rows = rows
            self.cells = cells
            text = TerminalText(rowCount: cells.count, columnCount: columns, screen: scrollback..<cells.count) {
                .init(cells: cells[$0], continuesTheRowAbove: wrapped.contains($0))
            }
        }

        private static func isWide(_ character: Character) -> Bool {
            let scalar = character.unicodeScalars.first!
            return scalar.properties.isEmojiPresentation || (0x3000...0x9FFF).contains(scalar.value)
                || (0xAC00...0xD7A3).contains(scalar.value)
        }

        /// Where some text stands, and a cell further on in it.
        func place(_ words: String, _ offset: Int = 0, occurrence: Int = 1, file: StaticString = #filePath, line: UInt = #line) -> TerminalText.Place {
            var left = occurrence
            for (row, cells) in cells.enumerated() {
                let columns = cells.indices.filter { !cells[$0].isRightHalf }
                let characters = columns.map { cells[$0].character }
                for start in characters.indices where characters[start...].starts(with: words) {
                    left -= 1
                    if left == 0 { return .init(row: row, col: columns[start + offset]) }
                }
            }
            XCTFail("\(words) is not on the screen", file: file, line: line)
            return .init(row: 0, col: 0)
        }

        func copied(_ stretch: TerminalText.Stretch?) -> String? {
            stretch.map { text.pieces(of: $0).map { text.characters(of: $0) + $0.ending.rawValue }.joined() }
        }

        func word(_ words: String, _ offset: Int = 0, occurrence: Int = 1) -> String? {
            copied(text.word(at: place(words, offset, occurrence: occurrence)))
        }

        func sentence(_ words: String, _ offset: Int = 0, occurrence: Int = 1) -> String? {
            copied(text.word(at: place(words, offset, occurrence: occurrence)).map(text.sentence))
        }

        func paragraph(_ words: String, _ offset: Int = 0, occurrence: Int = 1) -> String? {
            copied(text.word(at: place(words, offset, occurrence: occurrence)).map(text.paragraph))
        }

        func line(_ words: String, _ offset: Int = 0, occurrence: Int = 1) -> String? {
            copied(text.word(at: place(words, offset, occurrence: occurrence)).map(text.line))
        }

        /// From one place up to and with the end of another.
        func from(_ start: String, to end: String) -> String? {
            let from = place(start), last = place(end, end.count - 1)
            return copied(.init(start: from, end: .init(row: last.row, col: last.col + 1), area: text.area(at: from)))
        }
    }

    /// The picture of a session, 80 columns wide.
    private static let session = """
    ╭─── Harbor ───────────────────────────────────────────────────────────────────╮
    │ Welcome back                                                                 │
    │ ~/work/harbor                                                                │
    ╰──────────────────────────────────────────────────────────────────────────────╯

    ❯ why does the lantern list flicker

    ⏺ The list flickers because every lamp asks for its own picture (the loader
      has no shared queue, so forty requests start at once and the oldest one
      wins. The fix is small: keep one queue in LampLoader.swift and let each
      row wait for its turn. Rows that leave the screen give their place back.

      Two smaller things on the way:

      - The cache keeps pictures of 1.2 MB each, e.g. the ones of the harbor
        wall, and never drops one of them until the app ends
      - docs/lamps.md still names the old folder

    ⏺ Bash(swift test --filter LampTests)
      ⎿  Test Suite 'LampTests' passed
         Executed 12 tests, with 0 failures) in 0.41 seconds

        func next() -> Lamp? {
            guard !queue.isEmpty else { return nil }
            return queue.removeFirst()
        }

    ────────────────────────────────────────────────────────────────────────────────
    ❯ go on
    ────────────────────────────────────────────────────────────────────────────────
      ? for shortcuts
    """

    // MARK: - Words

    func testAWordIsWhatStandsBetweenBlanksWithoutItsPunctuation() {
        let screen = Screen(Self.session)
        XCTAssertEqual(screen.word("flickers", 3), "flickers")
        XCTAssertEqual(screen.word("queue, so", 1), "queue")
        XCTAssertEqual(screen.word("back.", 1), "back")
        XCTAssertEqual(screen.word("small:", 2), "small")
        XCTAssertEqual(screen.word("LampLoader.swift", 12), "LampLoader.swift")
        XCTAssertEqual(screen.word("~/work/harbor", 4), "~/work/harbor")
        XCTAssertEqual(screen.word("--filter", 0), "--filter")
        XCTAssertEqual(screen.word("'LampTests'", 4), "LampTests")
        XCTAssertEqual(screen.word("removeFirst()", 2), "queue.removeFirst")
        XCTAssertEqual(screen.word("e.g. the", 1), "e.g")
    }

    func testAWordCanBeAnAddressAnOptionOrAPlaceInAFile() {
        let screen = Screen("""
        see https://example.org/a/b?x=1&y=2#top, or <me@example.org>.
        make --jobs=4 $HOME/bin src/lamp_loader.swift:120:5: error
        it doesn't matter, really? 12:30 +5 % ... done
        """)
        XCTAssertEqual(screen.word("example.org/a"), "https://example.org/a/b?x=1&y=2#top")
        XCTAssertEqual(screen.word("me@"), "me@example.org")
        XCTAssertEqual(screen.word("jobs"), "--jobs=4")
        XCTAssertEqual(screen.word("HOME"), "$HOME/bin")
        XCTAssertEqual(screen.word("lamp_loader"), "src/lamp_loader.swift:120:5")
        XCTAssertEqual(screen.word("doesn't"), "doesn't")
        XCTAssertEqual(screen.word("really"), "really")
        XCTAssertEqual(screen.word("30"), "12:30")
    }

    /// The bracket used to take everything up to the one that closes it, which
    /// is over most of a page.
    func testABracketABulletAndABlankTakeTheNearestWord() {
        let screen = Screen(Self.session)
        XCTAssertEqual(screen.word("(the loader"), "the")
        XCTAssertEqual(screen.word("failures)", 8), "failures")
        XCTAssertEqual(screen.word("⏺ The list"), "The")
        XCTAssertEqual(screen.word("- The cache"), "The")
        XCTAssertEqual(screen.word("lamp asks", 4), "asks")
        XCTAssertEqual(screen.word("│ Welcome"), "Welcome")
        for filled in [false, true] {
            let screen = Screen(Self.session, filled: filled)
            XCTAssertEqual(screen.copied(screen.text.word(at: .init(row: screen.place("Two smaller").row, col: 70))), "way")
        }
    }

    func testARowWithoutWordsHasNone() {
        for filled in [false, true] {
            let screen = Screen(Self.session, filled: filled)
            XCTAssertNil(screen.text.word(at: .init(row: 4, col: 20)))
            XCTAssertNil(screen.text.word(at: screen.place("────────────────", 5, occurrence: 60)))
        }
    }

    func testWideCharactersAndEmojiAreTakenWhole() {
        let screen = Screen("done 🎉 灯台 lamp한글 ok")
        XCTAssertEqual(screen.word("🎉"), "🎉")
        XCTAssertEqual(screen.word("灯台", 1), "灯台")
        XCTAssertEqual(screen.word("한글"), "lamp한글")
        // The second half of 台, and of the emoji.
        XCTAssertEqual(screen.copied(screen.text.word(at: .init(row: 0, col: 11))), "灯台")
        XCTAssertEqual(screen.copied(screen.text.word(at: .init(row: 0, col: 6))), "🎉")
        // Half a character cannot be marked.
        let half = TerminalText.Stretch(start: .init(row: 0, col: 9), end: .init(row: 0, col: 11), area: screen.text.area(at: .init(row: 0, col: 9)))
        XCTAssertEqual(screen.copied(half), "灯台")
    }

    func testAWordGoesOnWhereTheTerminalWrapped() {
        let screen = Screen("see https://example.\norg/lamps now", columns: 20, wrapped: [1])
        XCTAssertEqual(screen.word("https"), "https://example.org/lamps")
        XCTAssertEqual(screen.word("lamps"), "https://example.org/lamps")
        let apart = Screen("see https://example.\norg/lamps now", columns: 20)
        XCTAssertEqual(apart.word("lamps"), "org/lamps")
    }

    // MARK: - Sentences

    func testASentenceRunsOverTheRowsOfAParagraph() {
        let screen = Screen(Self.session)
        XCTAssertEqual(screen.sentence("LampLoader"),
                       "The fix is small: keep one queue in LampLoader.swift and let each row wait for its turn.")
        XCTAssertEqual(screen.sentence("Rows"), "Rows that leave the screen give their place back.")
        XCTAssertEqual(screen.sentence("forty"),
                       "The list flickers because every lamp asks for its own picture (the loader has no shared queue, so forty "
                        + "requests start at once and the oldest one wins.")
    }

    /// Not in 1.2 or after e.g., and the bullet is no part of it.
    func testAPointInsideANumberOrAnAbbreviationDoesNotEndASentence() {
        let screen = Screen(Self.session)
        XCTAssertEqual(screen.sentence("cache"),
                       "The cache keeps pictures of 1.2 MB each, e.g. the ones of the harbor wall, and never drops one of them until the app ends")
        let more = Screen("Lamps, ropes, etc. are here (all of them!). Is it no. 5? No. It's v2.0… \"Fine.\" Then go", columns: 100)
        XCTAssertEqual(more.sentence("ropes"), "Lamps, ropes, etc. are here (all of them!).")
        XCTAssertEqual(more.sentence("Is it"), "Is it no. 5?")
        XCTAssertEqual(more.sentence("No. It"), "No.")
        XCTAssertEqual(more.sentence("v2"), "It's v2.0…")
        XCTAssertEqual(more.sentence("Fine"), "\"Fine.\"")
        XCTAssertEqual(more.sentence("go"), "Then go")
    }

    /// Each line of a listing is a sentence of its own: its end was meant.
    func testALineThatHadRoomForMoreEndsASentence() {
        let screen = Screen("harbor.txt\nlamps.md\nropes and knots")
        XCTAssertEqual(screen.sentence("lamps"), "lamps.md")
        XCTAssertEqual(screen.sentence("knots"), "ropes and knots")
    }

    // MARK: - Paragraphs and lines

    func testAParagraphOfClaudeCodeIsCopiedAsOneLine() {
        for filled in [false, true] {
            let screen = Screen(Self.session, filled: filled)
            XCTAssertEqual(screen.paragraph("forty"), """
            The list flickers because every lamp asks for its own picture (the loader has no shared queue, so forty \
            requests start at once and the oldest one wins. The fix is small: keep one queue in LampLoader.swift and let \
            each row wait for its turn. Rows that leave the screen give their place back.
            """)
            XCTAssertEqual(screen.paragraph("smaller"), "Two smaller things on the way:")
        }
    }

    func testAListItemWithItsIndentationIsOneParagraph() {
        let screen = Screen(Self.session)
        XCTAssertEqual(screen.paragraph("wall"),
                       "The cache keeps pictures of 1.2 MB each, e.g. the ones of the harbor wall, and never drops one of them until the app ends")
        XCTAssertEqual(screen.paragraph("folder"), "docs/lamps.md still names the old folder")
        // A program that goes on under the bullet, not under the text.
        let under = Screen("""
          1. Keep one queue for all lamps, and let each row wait
          for its turn before it asks
          2. Drop the pictures
          Then test it.
        """, columns: 60)
        XCTAssertEqual(under.paragraph("turn"), "Keep one queue for all lamps, and let each row wait for its turn before it asks")
        XCTAssertEqual(under.paragraph("Drop"), "Drop the pictures")
        XCTAssertEqual(under.paragraph("test"), "Then test it.")
    }

    func testAPromptAFrameLineAndAnotherIndentationEndAParagraph() {
        let screen = Screen(Self.session)
        XCTAssertEqual(screen.paragraph("go on"), "go on")
        XCTAssertEqual(screen.paragraph("why"), "why does the lantern list flicker")
        XCTAssertEqual(screen.paragraph("guard"), "guard !queue.isEmpty else { return nil }\nreturn queue.removeFirst()")
        let shell = Screen("""
        me@host harbor % ls
        lamps.md
        ropes.md
        me@host harbor % cat lamps.md
        """)
        XCTAssertEqual(shell.paragraph("ropes"), "lamps.md\nropes.md")
        XCTAssertEqual(shell.paragraph("cat"), "cat lamps.md")
        XCTAssertEqual(shell.line("cat"), "me@host harbor % cat lamps.md")
    }

    func testALineIsTheRowWithItsBulletAndAllThatTheTerminalWrapped() {
        let screen = Screen(Self.session)
        XCTAssertEqual(screen.line("cache"), "- The cache keeps pictures of 1.2 MB each, e.g. the ones of the harbor")
        XCTAssertEqual(screen.line("Welcome"), "Welcome back")
        let wrapped = Screen("tar -czf harbor.tgz \n--exclude lamps docs", columns: 20, wrapped: [1])
        XCTAssertEqual(wrapped.line("docs"), "tar -czf harbor.tgz --exclude lamps docs")
        XCTAssertEqual(wrapped.paragraph("tar"), "tar -czf harbor.tgz --exclude lamps docs")
    }

    // MARK: - What is copied

    func testCodeKeepsItsLinesAndTheIndentationInIt() {
        let screen = Screen(Self.session)
        let code = """
        func next() -> Lamp? {
            guard !queue.isEmpty else { return nil }
            return queue.removeFirst()
        }
        """
        XCTAssertEqual(screen.from("func next", to: "    }"), code)
        XCTAssertEqual(screen.from("next()", to: "removeFirst()"), String(code.dropFirst(5).dropLast(2)))
    }

    /// Also where its lines are so long that the next word would not have
    /// fitted.
    func testLongLinesOfCodeAndLogsAreNotJoined() {
        let code = """
            let lamps = harbor.lamps.filter { $0.isLit && !$0.isBroken }
            let ropes = harbor.ropes.sorted { $0.length < $1.length }
        """
        XCTAssertEqual(Screen(code, columns: 66).paragraph("lamps"), """
        let lamps = harbor.lamps.filter { $0.isLit && !$0.isBroken }
        let ropes = harbor.ropes.sorted { $0.length < $1.length }
        """)
        let log = """
        12:00:01 lamp server started on the north wall and waits
        12:00:02 lamp server found another one near the old gate
        """
        XCTAssertEqual(Screen(log, columns: 58).paragraph("north"), log)
        let list = """
        Fix the lamp loader so that it asks for one picture
        Fix the rope store so that it counts the knots too
        """
        XCTAssertEqual(Screen(list, columns: 54).paragraph("rope"), list)
        let path = "Compiling lamps\n/Users/me/work/harbor/Sources/Lamps/LampLoader.swift"
        XCTAssertEqual(Screen(path, columns: 54).paragraph("Compiling"), path)
    }

    /// A row that had room for the next word ends there because it was meant to,
    /// also in the middle of running text.
    func testALineEndThatNobodyHadToMakeStays() {
        let text = """
        The harbor has forty lamps, and each of them is lit by hand
        when the evening comes.
        Nobody knows who began with it, but the list of the names
        is kept in the old tower.
        """
        XCTAssertEqual(Screen(text, columns: 64).paragraph("evening"), """
        The harbor has forty lamps, and each of them is lit by hand when the evening comes.
        Nobody knows who began with it, but the list of the names is kept in the old tower.
        """)
        XCTAssertEqual(Screen(text, columns: 80).paragraph("evening"), text)
    }

    /// Text that was wrapped for a narrower window than this one, or by a
    /// program with a width of its own.
    func testTextWithAWidthOfItsOwnIsJoinedToo() {
        let screen = Screen("""
          The harbor has forty lamps, and each of them is
          lit by hand when the evening comes. Nobody knows
          who began with it, but the list of the names is
          kept in the old tower.
        """, columns: 120)
        XCTAssertEqual(screen.paragraph("evening"), """
        The harbor has forty lamps, and each of them is lit by hand when the evening comes. Nobody knows who began \
        with it, but the list of the names is kept in the old tower.
        """)
        // Two rows are no proof.
        let two = Screen("The harbor has forty lamps\nand one tower", columns: 120)
        XCTAssertEqual(two.paragraph("forty"), "The harbor has forty lamps\nand one tower")
    }

    func testAListKeepsItsLinesAndAWrappedItemIsOne() {
        let screen = Screen(Self.session)
        XCTAssertEqual(screen.from("Two smaller", to: "folder"), """
        Two smaller things on the way:

        - The cache keeps pictures of 1.2 MB each, e.g. the ones of the harbor wall, and never drops one of them until the app ends
        - docs/lamps.md still names the old folder
        """)
    }

    func testATableKeepsItsLinesAndLosesItsSides() {
        let screen = Screen("""
          Here it is:

          ┌───────┬────────┐
          │ Lamp  │ State  │
          ├───────┼────────┤
          │ north │ lit    │
          │ south │ broken │
          └───────┴────────┘
        """)
        XCTAssertEqual(screen.word("broken"), "broken")
        XCTAssertEqual(screen.line("south"), "south │ broken")
        XCTAssertEqual(screen.paragraph("south"), "north │ lit\nsouth │ broken")
        XCTAssertEqual(screen.from("Lamp", to: "broken"), "Lamp  │ State\n──────┼────────\nnorth │ lit\nsouth │ broken")
    }

    /// Text inside a box and beside it, copied together.
    func testABoxAmongOtherTextLosesItsSidesToo() {
        let screen = Screen("""
        ╭─── Harbor ─────────╮
        │ Welcome back       │
        │   ~/work/harbor    │
        ╰────────────────────╯

        ❯ make lamps
          done
        """, columns: 30)
        XCTAssertEqual(screen.text.pieces(of: screen.text.everything(in: .init(rows: 0..<7, columns: 0..<30))).map {
            screen.text.characters(of: $0) + $0.ending.rawValue
        }.joined(), " Welcome back\n   ~/work/harbor\n────────────────────\n\n❯ make lamps\n  done")
    }

    /// A table that fills the screen looks like panes at the first glance.
    func testATableThatFillsTheScreenIsNoSetOfPanes() {
        let table = """
        ┌───────┬────────┐
        │ Lamp  │ State  │
        ├───────┼────────┤
        │ north │ lit    │
        └───────┴────────┘
        """
        XCTAssertEqual(Screen(table, columns: 18).line("north"), "north │ lit")
        let scrolled = table.split(separator: "\n").dropFirst().joined(separator: "\n")
        XCTAssertEqual(Screen(scrolled, columns: 18).line("north"), "north │ lit")
    }

    func testTheSidesOfABoxAndTheBarOfAQuoteAreLeftOut() {
        let screen = Screen("""
          ╭──────────────────────────────────────╮
          │ > please look at the lamps of the    │
          │   harbor again, all of them          │
          ╰──────────────────────────────────────╯

          ▎ Lamps are lit by hand, one after
          ▎ the other.
        """, columns: 42)
        XCTAssertEqual(screen.paragraph("harbor"), "please look at the lamps of the harbor again, all of them")
        XCTAssertEqual(screen.paragraph("hand"), "Lamps are lit by hand, one after the other.")
        XCTAssertEqual(screen.copied(screen.text.everything(in: screen.text.area(at: screen.place("harbor")))),
                       "> please look at the lamps of the harbor again, all of them")
    }

    func testTheLinesOfATreeStay() {
        let tree = "harbor\n├── docs\n│   ├── lamps.md\n│   └── ropes.md\n└── tower"
        let screen = Screen(tree)
        XCTAssertEqual(screen.from("harbor", to: "tower"), tree)
        XCTAssertEqual(screen.line("ropes"), "│   └── ropes.md")
    }

    // MARK: - Panes

    private static let panes = """
    ❯ how many lamps are lit              │me@host harbor % ls
                                          │docs  lamps  tower
    ⏺ Thirty of the forty lamps are lit.  │me@host harbor % cat lamps/north
      The others wait for new glass, and  │north 1
      the tower has none.                 │north 2
                                          │north 3
      Shall I write the list?             │me@host harbor %
    [0] 0:claude*
    """

    func testTextStaysInItsPane() {
        for filled in [false, true] {
            let screen = Screen(Self.panes, columns: 72, filled: filled)
            XCTAssertEqual(screen.paragraph("others"),
                           "Thirty of the forty lamps are lit. The others wait for new glass, and the tower has none.")
            XCTAssertEqual(screen.line("others"), "The others wait for new glass, and")
            XCTAssertEqual(screen.paragraph("north 2"), "north 1\nnorth 2\nnorth 3")
            XCTAssertEqual(screen.from("Thirty", to: "Shall"),
                           "Thirty of the forty lamps are lit. The others wait for new glass, and the tower has none.\n\nShall")
            let left = screen.text.area(at: screen.place("lamps are lit"))
            XCTAssertEqual(left, .init(rows: 0..<7, columns: 0..<38))
            XCTAssertEqual(screen.text.area(at: screen.place("north 1")), .init(rows: 0..<7, columns: 39..<72))
            XCTAssertEqual(screen.text.area(at: screen.place("claude")), .init(rows: 0..<8, columns: 0..<72))
            // The line between the panes: the nearer word, and its pane.
            XCTAssertEqual(screen.text.word(at: .init(row: 3, col: 38))?.area.columns, 39..<72)
        }
    }

    func testPanesAboveAndBelowALine() {
        let screen = Screen("""
        build ok               │tests ok
        three lamps            │forty lamps
        ───────────────────────┴──────────────────────
        the log of the harbor runs over the whole width
        ─────────────┬────────────────────────────────
        left below   │right below
        more of it   │and more
        and the end  │of this
        """, columns: 47)
        XCTAssertEqual(screen.text.area(at: screen.place("tests")), .init(rows: 0..<2, columns: 24..<47))
        XCTAssertEqual(screen.text.area(at: screen.place("right below")), .init(rows: 5..<8, columns: 14..<47))
        XCTAssertEqual(screen.paragraph("harbor"), "the log of the harbor runs over the whole width")
    }

    /// A marking that was made before output scrolled gets its pane as it is
    /// now, also when its text begins in a box that a program drew there.
    func testAStretchGetsThePaneItIsInNow() {
        let screen = Screen("""
        ╭─────────────────╮ │north 1
        │ lamps           │ │north 2
        ╰─────────────────╯ │north 3
        thirty lamps        │north 4
        [0] 0:claude*
        """, columns: 40)
        let pane = TerminalText.Area(rows: 0..<4, columns: 0..<20), box = TerminalText.Area(rows: 1..<2, columns: 1..<18)
        let start = screen.place("lamps"), end = screen.place("thirty", 6)
        for (old, now) in [(TerminalText.Area(rows: 0..<2, columns: 0..<20), pane), (.init(rows: 0..<1, columns: 1..<18), box)] {
            let stretch = screen.text.renewed(.init(start: start, end: end, area: old))
            XCTAssertEqual(stretch, .init(start: start, end: end, area: now))
        }
        XCTAssertEqual(screen.text.area(at: start), box)
    }

    /// zellij draws a box around every pane.
    func testPanesInBoxesOfTheirOwn() {
        let screen = Screen("""
        ┌ Pane #1 ───────────┐┌ Pane #2 ───────────┐
        │harbor % ls         ││north 1             │
        │docs  lamps  tower  ││north 2             │
        └────────────────────┘└────────────────────┘
        """, columns: 44)
        XCTAssertEqual(screen.paragraph("north 1"), "north 1\nnorth 2")
        XCTAssertEqual(screen.line("docs"), "docs  lamps  tower")
        // Its upper corners scrolled off.
        let cut = Screen("│north 1  │\n│north 2  │\n└─────────┘", columns: 20)
        XCTAssertEqual(cut.text.area(at: cut.place("north 2")), .init(rows: 0..<2, columns: 1..<10))
    }

    // MARK: - The borders of panes

    /// Two panes beside one another, the right one with another below it, as
    /// tmux draws them with each of its `pane-border-lines`.
    private static func borders(_ upright: Character, _ across: Character, _ joint: Character) -> String {
        """
        ❯ how many lamps are lit     |docs  lamps  tower
                                     |me@host harbor %
        ⏺ Thirty of them.            |
          The others wait for glass  +--------------------
                                     |north 1
          Shall I write the list?    |north 2
                                     |north 3
        [0] 0:claude*
        """.replacingOccurrences(of: "|", with: String(upright)).replacingOccurrences(of: "-", with: String(across))
            .replacingOccurrences(of: "+", with: String(joint))
    }

    func testTheBorderOfAPaneIsFoundUnderAThickFinger() {
        for (upright, across, joint) in [("│", "─", "├"), ("┃", "━", "┣"), ("║", "═", "╠"), ("|", "-", "+")] as [(Character, Character, Character)] {
            let text = Screen(Self.borders(upright, across, joint), columns: 50).text
            let name = "\(upright)"
            for row in 0..<7 {
                for col in 28...30 {
                    XCTAssertEqual(text.border(near: .init(row: row, col: col)), .init(row: row, col: 29), name)
                }
                XCTAssertNil(text.border(near: .init(row: row, col: 27)), "\(name) \(row)")
            }
            for row in 0..<7 { XCTAssertNil(text.border(near: .init(row: row, col: 31)), "\(name) \(row)") }
            XCTAssertNil(text.border(near: .init(row: 7, col: 29)), "\(name): the status line")
        }
    }

    /// tmux's line across cannot be told from one that a program draws over the
    /// whole width, as Claude Code does over and under what one types.
    func testALineAcrossTheWholeWindowIsNoBorder() {
        for picture in [
            "docs  lamps  tower\nme@host harbor %\n─── 1 \"log\" ──────────────────\nnorth 1\n[0] 0:zsh*",
            "Thirty lamps are lit.\n\n──────────────────────────────\n❯ \n──────────────────────────────\n  ? for shortcuts\n[0] 0:claude*",
        ] {
            let screen = Screen(picture, columns: 30)
            for row in screen.rows.indices {
                for col in 0..<30 { XCTAssertNil(screen.text.border(near: .init(row: row, col: col)), "row \(row), column \(col) of\n\(picture)") }
            }
        }
    }

    /// The bar beside a quote that is longer than the screen, and a dashed line.
    func testABarThatTmuxDoesNotDrawIsNoBorder() {
        for bar in ["▎", "▏", "▌", "▐", "┆", "╎"] {
            let text = Screen(Array(repeating: "  \(bar) lamps are lit by hand", count: 9).joined(separator: "\n"), columns: 30).text
            for col in 0..<30 { XCTAssertNil(text.border(near: .init(row: 4, col: col)), "\(bar) \(col)") }
        }
    }

    /// Claude Code draws lines over and under what one types. In a pane beside
    /// another they do not reach the border, which has no joint there.
    func testALineAcrossOnePaneIsNoBorder() {
        let text = Screen("""
        north 1      │ done
        north 2      │─────────────────
        north 3      │ > lamps
        north 4      │─────────────────
        north 5      │  ? for shortcuts
        [0] 0:claude*
        """, columns: 31).text
        for row in 0..<5 { XCTAssertNil(text.border(near: .init(row: row, col: 20)), "\(row)") }
        XCTAssertEqual(text.border(near: .init(row: 1, col: 14)), .init(row: 1, col: 13))
    }

    /// Swipes over what programs draw in their text are no drags of a border.
    func testLinesInATextAreNoBorders() {
        let pictures = [
            """
              ┌───────┬────────┐
              │ Lamp  │ State  │
              ├───────┼────────┤
              │ north │ lit    │
              │ south │ broken │
              └───────┴────────┘
              done
            """,
            """
            +-------+--------+
            | Lamp  | State  |
            +-------+--------+
            | north | lit    |
            | south | broken |
            +-------+--------+
            done
            """,
            "text\n| Lamp | State |\n|------|-------|\n| north | lit |\n| south | lit |\ntext\ntext\n[0] 0:claude*",
            "harbor\n├── docs\n│   ├── lamps.md\n│   ├── glass.md\n│   └── ropes.md\n└── tower\n\n\n",
            "text\n\n▎ Lamps are lit\n▎ by hand, one\n▎ after the\n▎ other.\n\ntext\ntext",
            "text\n╭────────────────────────────╮\n│ > lamps                    │\n│   and ropes                │\n│   and glass                │\n╰────────────────────────────╯\n",
            "text\n  ──────── lamps ────────\ntext",
            "│\ntext\ntext ─ text\ntext\n\n|",
        ]
        for picture in pictures {
            // Among other text: one that fills the screen looks like panes.
            let screen = Screen("text\ntext\ntext\n\(picture)\ntext\ntext\ntext", columns: 30)
            for row in screen.rows.indices {
                for col in 0..<30 { XCTAssertNil(screen.text.border(near: .init(row: row, col: col)), "row \(row), column \(col) of\n\(picture)") }
            }
        }
    }

    /// In the scrollback nothing is a border.
    func testTheScrollbackHasNoBorders() {
        let text = Screen("│\n│\n│\n│\n│\n│\n│\n│", columns: 10, scrollback: 4).text
        XCTAssertNil(text.border(near: .init(row: 2, col: 0)))
        XCTAssertEqual(text.border(near: .init(row: 5, col: 0)), .init(row: 5, col: 0))
    }

    // MARK: - The marking

    /// Rows after the first begin where the text begins, and end where it ends.
    func testThePiecesAreWhereTheTextIs() {
        let screen = Screen(Self.session, filled: true)
        let word = screen.text.word(at: screen.place("forty"))!
        let pieces = screen.text.pieces(of: screen.text.paragraph(around: word))
        XCTAssertEqual(pieces.map(\.row), [7, 8, 9, 10])
        XCTAssertEqual(pieces.map(\.columns), [2..<75, 2..<73, 2..<73, 2..<74])
    }

    func testNothingIsMarkedInBlanks() {
        let screen = Screen(Self.session)
        let area = screen.text.area(at: .init(row: 4, col: 0))
        XCTAssertEqual(screen.text.pieces(of: .init(start: .init(row: 4, col: 3), end: .init(row: 4, col: 60), area: area)), [])
        XCTAssertEqual(screen.text.pieces(of: .init(start: .init(row: 5, col: 50), end: .init(row: 7, col: 0), area: area)), [])
    }

    func testEverythingIsAllRowsWithoutTheBlankOnesAtTheEnds() {
        let screen = Screen("\n  one\n\n  two\n\n\n")
        XCTAssertEqual(screen.copied(screen.text.everything(in: screen.text.area(at: .init(row: 0, col: 0)))), "one\n\ntwo")
    }
}
