import Foundation
import Testing
@testable import VaultKit

@Suite struct NoteOutlineTests {
    /// The text with the section of heading `index` moved before heading `destination`, or nil when it doesn't move.
    /// It also checks that every heading's id in the new outline is the location the move says it went to.
    private func move(_ index: Int, before destination: Int, in text: String) -> String? {
        let headings = NoteOutline.headings(in: text)
        guard let move = NoteOutline.moveSection(index, before: destination, in: headings, text: text) else { return nil }
        let moved = TextEdit.applying(move.edits, to: text)
        let after = Dictionary(uniqueKeysWithValues: NoteOutline.headings(in: moved).map { ($0.id, $0.text) })
        for heading in headings {
            #expect(after[move.location(after: heading.id)] == heading.text, "\(heading.text) in \(moved.debugDescription)")
        }
        return moved
    }

    @Test func indentsHeadingsUnderTheOnesTheySitIn() {
        let text = """
        ---
        tags: [a]
        ---
        Intro
        # Note
        ### Skipped a level
        ## Plan
        ### Week **1**
        ## Other
        """
        let headings = NoteOutline.headings(in: text)
        #expect(headings.map(\.text) == ["Note", "Skipped a level", "Plan", "Week 1", "Other"])
        #expect(headings.map(\.depth) == [0, 1, 1, 2, 1])
        #expect(headings.map(\.level) == [1, 3, 2, 3, 2])
        #expect(headings.map(\.line) == [4, 5, 6, 7, 8])
        // The path names headings as the note writes them, the way a link does.
        #expect(headings[3].path == ["Note", "Plan", "Week **1**"])
        #expect(headings[3].subpath == .headings(["Note", "Plan", "Week **1**"]))
        #expect((text as NSString).substring(with: headings[2].range) == "## Plan")
    }

    @Test func leavesOutHeadingsInCodeQuotesCalloutsAndLists() {
        let text = "# A\n```\n# not a heading\n```\n> ## Quoted\n> [!note]\n> # In a callout\n- # In a list\n# B\n"
        let headings = NoteOutline.headings(in: text)
        #expect(headings.map(\.text) == ["A", "B"])
        // A heading in a quote belongs to the section it sits in.
        #expect((text as NSString).substring(with: headings[0].section) == "# A\n```\n# not a heading\n```\n> ## Quoted\n> [!note]\n> # In a callout\n- # In a list\n")
    }

    @Test func leavesOutHeadingsInComments() {
        let text = "# Visível\n\n%%\n# Escondido\n%%\n\n## Outro\n"
        let headings = NoteOutline.headings(in: text)
        #expect(headings.map(\.text) == ["Visível", "Outro"])
        #expect(headings.map(\.depth) == [0, 1])
        #expect(headings[0].section == NSRange(location: 0, length: (text as NSString).length))
    }

    @Test func readsAPercentPairInAFormulaAsText() {
        let headings = NoteOutline.headings(in: "$$\n%% a\n$$\n\n# Depois $x^2$\n")
        #expect(headings.map(\.text) == ["Depois $x^2$"])
    }

    @Test func keepsTheHeadingsAfterACalloutHeadingUnderTheirOwnParent() {
        let headings = NoteOutline.headings(in: "# A\n> [!note]\n> # Q\n## B\n### C\n")
        #expect(headings.map(\.text) == ["A", "B", "C"])
        #expect(headings.map(\.depth) == [0, 1, 2])
        #expect(headings.map(\.path) == [["A"], ["A", "B"], ["A", "B", "C"]])
    }

    @Test func takesBothLinesOfASetextHeading() {
        let text = "Title\n=====\nText.\n## Sub\n"
        let headings = NoteOutline.headings(in: text)
        #expect(headings.map(\.text) == ["Title", "Sub"])
        #expect((text as NSString).substring(with: headings[0].range) == "Title\n=====")
        #expect(headings[0].section == NSRange(location: 0, length: (text as NSString).length))
    }

    @Test func findsTheHeadingTheCaretIsUnder() {
        let text = "Intro\n# A\nText\n## B\nMore\n"
        let headings = NoteOutline.headings(in: text)
        #expect(NoteOutline.headingIndex(at: 2, in: headings) == nil)
        #expect(NoteOutline.headingIndex(at: 6, in: headings) == 0)
        #expect(NoteOutline.headingIndex(at: 12, in: headings) == 0)
        #expect(NoteOutline.headingIndex(at: 16, in: headings) == 1)
        #expect(NoteOutline.headingIndex(at: (text as NSString).length, in: headings) == 1)
    }

    @Test func movesASectionUpWithEverythingUnderIt() {
        let text = "# A\na\n# B\nb\n## B1\nb1\n"
        #expect(move(1, before: 0, in: text) == "# B\nb\n## B1\nb1\n# A\na\n")
    }

    @Test func movesASectionDownAndToTheEnd() {
        let text = "# A\na\n# B\nb\n# C\nc\n"
        #expect(move(0, before: 2, in: text) == "# B\nb\n# A\na\n# C\nc\n")
        #expect(move(0, before: 3, in: text) == "# B\nb\n# C\nc\n# A\na\n")
    }

    @Test func keepsANoteWithoutAFinalLineBreakThatWay() {
        #expect(move(1, before: 0, in: "# A\na\n# B\nb") == "# B\nb\n# A\na")
        #expect(move(0, before: 2, in: "# A\na\n# B\nb") == "# B\nb\n# A\na")
    }

    @Test func keepsTheBlankLinesBetweenSectionsAndTheNoteEnding() {
        let text = "# A\n\na\n\n# B\n\nb\n\n## B1\n\nb1\n\n# C\n\nc\n"
        #expect(move(3, before: 0, in: text) == "# C\n\nc\n\n# A\n\na\n\n# B\n\nb\n\n## B1\n\nb1\n")
        #expect(move(1, before: 0, in: text) == "# B\n\nb\n\n## B1\n\nb1\n\n# A\n\na\n\n# C\n\nc\n")
        #expect(move(0, before: 4, in: text) == "# B\n\nb\n\n## B1\n\nb1\n\n# C\n\nc\n\n# A\n\na\n")
        #expect(move(2, before: 4, in: text) == "# A\n\na\n\n# B\n\nb\n\n# C\n\nc\n\n## B1\n\nb1\n")
    }

    @Test func keepsASetextHeadingApartFromTheTextAboveIt() throws {
        let moved = try #require(move(1, before: 0, in: "A\n===\n\ntexto a\n\nB\n===\n\ntexto b"))
        #expect(moved == "B\n===\n\ntexto b\n\nA\n===\n\ntexto a")
        #expect(NoteOutline.headings(in: moved).map(\.text) == ["B", "A"])
    }

    /// A section that lands right above a setext heading, or brings one under text it would join, gets a blank line
    /// there. Other separators stay as they were.
    @Test(arguments: [
        ("# A\na\n\n# X\nB\n===\n", 0, 2, "# X\n\n# A\na\n\nB\n===\n"),
        ("B\n===\nb\n# A\na\n\n# C\n", 1, 0, "# A\na\n\nB\n===\nb\n\n# C\n"),
        ("# X\nx\n\n# A\nB\n===\n", 1, 0, "# A\n\n# X\nx\n\nB\n===\n"),
        ("# A\na\n# X\nB\n===\n", 0, 2, "# X\n# A\na\n\nB\n===\n"),
        ("intro\n# X\nx\n\nB\n===\nb\n", 1, 0, "intro\n\nB\n===\nb\n\n# X\nx\n"),
        ("B\n===\nb\n# X\nx\n", 0, 2, "# X\nx\n\nB\n===\nb\n"),
        ("intro\n# A\na\n\nB\n===\nb\n", 0, 2, "intro\n\nB\n===\nb\n\n# A\na\n"),
        ("# A\r\na\r\n\r\n# X\r\nB\r\n===\r\n", 0, 2, "# X\r\n\r\n# A\r\na\r\n\r\nB\r\n===\r\n"),
    ])
    func keepsASetextHeadingApartFromTheParagraphTheMovePutsAboveIt(
        text: String, index: Int, destination: Int, expected: String
    ) throws {
        let moved = try #require(move(index, before: destination, in: text))
        #expect(moved == expected)
        #expect(NoteOutline.headings(in: moved).count == NoteOutline.headings(in: text).count)
    }

    /// Moving the last section up and back down gives the note back byte for byte.
    @Test(arguments: [
        "# A\n\na\n\n# B\n\nb\n",
        "# A\n\na\n\n# B\n\nb",
        "# A\n\na\n\n# B\n\nb\n\n",
        "# A\n\na  \n\n# B\n\nb  \n",
        "# A\r\n\r\na\r\n\r\n# B\r\n\r\nb\r\n",
    ])
    func movesASectionThereAndBack(text: String) throws {
        let up = try #require(move(1, before: 0, in: text))
        #expect(NoteOutline.headings(in: up).map(\.text) == ["B", "A"])
        #expect(move(0, before: 2, in: up) == text)
    }

    @Test func keepsWindowsLineBreaks() {
        #expect(move(1, before: 0, in: "# A\r\na\r\n# B\r\nb") == "# B\r\nb\r\n# A\r\na")
        #expect(move(0, before: 2, in: "# A\r\na\r\n# B\r\nb\r\n") == "# B\r\nb\r\n# A\r\na\r\n")
    }

    @Test func leavesTheFrontmatterAndTheTextBeforeTheFirstHeading() {
        let text = "---\nx: 1\n---\nIntro\n# A\na\n# B\nb\n"
        #expect(move(1, before: 0, in: text) == "---\nx: 1\n---\nIntro\n# B\nb\n# A\na\n")
    }

    @Test func movesASubheadingOutOfItsSection() {
        let text = "# A\n## A1\nx\n# B\n"
        #expect(move(1, before: 0, in: text) == "## A1\nx\n# A\n# B\n")
        #expect(move(1, before: 3, in: text) == "# A\n# B\n## A1\nx\n")
    }

    @Test func doesNothingForADropInsideOrNextToItsOwnSection() {
        let text = "# A\n## A1\n# B\n"
        #expect(move(0, before: 0, in: text) == nil)
        #expect(move(0, before: 1, in: text) == nil)
        #expect(move(0, before: 2, in: text) == nil)
        #expect(move(2, before: 3, in: text) == nil)
    }

    @Test func movesAQuotedHeadingWithItsSection() {
        let text = "# A\n> ## Q\n# B\n"
        #expect(move(1, before: 0, in: text) == "# B\n# A\n> ## Q\n")
    }

    @Test func makesEditsInOrderThatDontOverlap() throws {
        let text = "# A\na\n# B\nb\n# C\nc\n"
        let headings = NoteOutline.headings(in: text)
        for (index, destination) in [(2, 0), (0, 3), (1, 0), (0, 2)] {
            let edits = try #require(NoteOutline.moveSection(index, before: destination, in: headings, text: text)).edits
            #expect(edits.count == 2)
            #expect(NSMaxRange(edits[0].range) <= edits[1].range.location)
        }
    }

    @Test func movesASectionPastTheOneNextToItAtItsLevel() throws {
        let text = "# P\n## A\na\n### A1\n## B\nb\n# Q\n## C\n"
        let headings = NoteOutline.headings(in: text)
        func moved(_ index: Int, up: Bool) -> String? {
            NoteOutline.destination(movingSectionOf: index, up: up, in: headings)
                .flatMap { move(index, before: $0, in: text) }
        }
        #expect(moved(3, up: true) == "# P\n## B\nb\n## A\na\n### A1\n# Q\n## C\n")
        #expect(moved(1, up: false) == "# P\n## B\nb\n## A\na\n### A1\n# Q\n## C\n")
        #expect(moved(4, up: true) == "# Q\n## C\n# P\n## A\na\n### A1\n## B\nb\n")
        // Each end of a parent's section stops it.
        #expect(moved(1, up: true) == nil)
        #expect(moved(3, up: false) == nil)
        #expect(moved(5, up: true) == nil)
        #expect(moved(2, up: false) == nil)
    }

    /// Pressing Move Section Up or Down again moves the same section, as the outline's selection follows it.
    @Test(arguments: [
        ("# A\na\n# B\nb\n# C\nc\n", "A", false, "# B\nb\n# C\nc\n# A\na\n"),
        ("# A\na\n# B\nbbbbbbbb\n# C\nc\n", "C", true, "# C\nc\n# A\na\n# B\nbbbbbbbb\n"),
        ("# A\na\n# B\nb\n# C\nc", "A", false, "# B\nb\n# C\nc\n# A\na"),
        ("# A\n\na\n\n# B\n\nb\n\n# C\n\nc\n", "C", true, "# C\n\nc\n\n# A\n\na\n\n# B\n\nb\n"),
    ])
    func movesTheSameSectionTwice(text: String, heading: String, up: Bool, expected: String) throws {
        var text = text
        var selected = try #require(NoteOutline.headings(in: text).first { $0.text == heading }).id
        for _ in 0..<2 {
            let headings = NoteOutline.headings(in: text)
            let index = try #require(headings.firstIndex { $0.id == selected })
            let destination = try #require(NoteOutline.destination(movingSectionOf: index, up: up, in: headings))
            let move = try #require(NoteOutline.moveSection(index, before: destination, in: headings, text: text))
            text = TextEdit.applying(move.edits, to: text)
            selected = move.location(after: selected)
        }
        #expect(text == expected)
        #expect(NoteOutline.headings(in: text).first { $0.id == selected }?.text == heading)
    }

    @Test func locatesTheHeadingOnALine() throws {
        let text = "## Notes\na\n## Notes\nb\n\nTitle\n---\n"
        let second = try #require(AnchorLocator.locate(headingOnLine: 2, in: text))
        #expect(second.line == 2)
        #expect(text[second.range] == "## Notes")
        #expect(text[try #require(AnchorLocator.locate(headingOnLine: 5, in: text)).range] == "Title\n---")
        #expect(AnchorLocator.locate(headingOnLine: 1, in: text) == nil)
        #expect(AnchorLocator.locate(headingOnLine: 40, in: text) == nil)
    }
}
