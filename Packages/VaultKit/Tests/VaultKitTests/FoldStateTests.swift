import Foundation
import Testing
@testable import VaultKit

@Suite struct FoldStateTests {
    /// `text` with the fold on the line holding `header` folded.
    func folded(_ text: String, at header: String) throws -> FoldState {
        let nsText = text as NSString
        let fold = try #require(FoldRanges(text).fold(onLineAt: nsText.range(of: header).location))
        return FoldState([fold])
    }

    func location(of string: String, in text: String) -> Int {
        (text as NSString).range(of: string).location
    }

    /// The text `state`'s folds hide, joined.
    func hidden(_ state: FoldState, in text: String) -> [String] {
        state.folds.map { (text as NSString).substring(with: $0.body) }
    }

    /// Replaces `range` with `replacement` and moves the folds along, as the editor does after a keystroke.
    func edit(_ text: inout String, _ state: inout FoldState, replacing range: NSRange, with replacement: String) -> [FoldState.Fold] {
        let nsText = NSMutableString(string: text)
        nsText.replaceCharacters(in: range, with: replacement)
        text = nsText as String
        let edit = LivePreviewTracker.Edit(range: NSRange(location: range.location, length: (replacement as NSString).length),
                                           changeInLength: (replacement as NSString).length - range.length)
        return state.apply(edit, in: nsText)
    }

    @Test func theCaretSkipsOverAFold() throws {
        let text = "## A\nx\ny\n\n## B\n"
        let state = try folded(text, at: "## A")
        let nsText = text as NSString
        let inside = location(of: "y", in: text)
        // Forward to the blank line after it, back to the end of the heading.
        #expect(state.snappedCaret(inside, movingBackward: false, in: nsText) == location(of: "\n\n", in: text) + 1)
        #expect(state.snappedCaret(inside, movingBackward: true, in: nsText) == 4)
        // The end of the heading and the line after the fold are in sight.
        #expect(state.snappedCaret(4, movingBackward: false, in: nsText) == 4)
        #expect(state.fold(hiding: location(of: "\n\n", in: text) + 1, in: nsText) == nil)
    }

    @Test func aFoldAtTheEndOfTheNoteHidesTheVeryEnd() throws {
        let text = "## A\nx\ny"
        let state = try folded(text, at: "## A")
        let nsText = text as NSString
        #expect(state.fold(hiding: nsText.length, in: nsText) != nil)
        #expect(state.snappedCaret(nsText.length, movingBackward: false, in: nsText) == 4)
        // With a line break at the end, the empty line after it shows.
        let withBreak = "## A\nx\ny\n"
        let other = try folded(withBreak, at: "## A")
        #expect(other.fold(hiding: (withBreak as NSString).length, in: withBreak as NSString) == nil)
    }

    @Test func nestedFoldsSnapToTheOuterOne() throws {
        let text = "# A\n## B\nx\n# C\n"
        let ranges = FoldRanges(text)
        let state = FoldState(ranges.folds.filter { $0.kind != .heading(level: 3) })
        #expect(state.folds.count == 2)
        #expect(state.snappedCaret(location(of: "x", in: text), movingBackward: true, in: text as NSString) == 3)
        #expect(state.snappedCaret(location(of: "x", in: text), movingBackward: false, in: text as NSString) == location(of: "# C", in: text))
    }

    @Test func typingOnTheFirstLineKeepsTheFold() throws {
        var text = "## A\nx\n\n## B\n"
        var state = try folded(text, at: "## A")
        #expect(edit(&text, &state, replacing: NSRange(location: 4, length: 0), with: "bc").isEmpty)
        #expect(hidden(state, in: text) == ["x\n"])
        // Return at the end of the heading puts a line between it and what it hides, which stays hidden.
        #expect(edit(&text, &state, replacing: NSRange(location: 6, length: 0), with: "\n").isEmpty)
        #expect(text == "## Abc\n\nx\n\n## B\n")
        #expect(hidden(state, in: text) == ["x\n"])
        #expect(state.folds.first?.header == NSRange(location: 0, length: 7))
    }

    @Test func linesTypedAfterAFoldStayOutOfIt() throws {
        var text = "## A\nx\n\n## B\n"
        var state = try folded(text, at: "## A")
        let after = location(of: "\n\n", in: text) + 1
        #expect(edit(&text, &state, replacing: NSRange(location: after, length: 0), with: "novo").isEmpty)
        #expect(hidden(state, in: text) == ["x\n"])
    }

    @Test func editsAboveMoveTheFold() throws {
        var text = "intro\n## A\nx\n"
        var state = try folded(text, at: "## A")
        _ = edit(&text, &state, replacing: NSRange(location: 0, length: 5), with: "começo longo")
        #expect(hidden(state, in: text) == ["x\n"])
        #expect(state.folds.first?.header.location == location(of: "## A", in: text))
    }

    /// In `## A\nx\ny\nafter\n`, whose heading hides `x\ny\n`: Backspace at the start of `after`, which deletes the
    /// last hidden line break, Delete at the end of the heading, which joins the first hidden line to it, and a
    /// selection from the heading to past the fold.
    @Test(arguments: [(8, 1), (4, 1), (2, 8)])
    func anEditThatReachesIntoAFoldUnfoldsIt(location: Int, length: Int) throws {
        var text = "## A\nx\ny\nafter\n"
        var state = try folded(text, at: "## A")
        let unfolded = edit(&text, &state, replacing: NSRange(location: location, length: length), with: "")
        #expect(unfolded.count == 1)
        #expect(state.isEmpty)
    }

    @Test func pastingInsideAFoldUnfoldsIt() throws {
        var text = "- a\n  - b\n- c\n"
        var state = try folded(text, at: "- a")
        #expect(edit(&text, &state, replacing: NSRange(location: location(of: "b", in: text), length: 0), with: "x").count == 1)
    }

    @Test func aHeadingThatIsNoLongerOneUnfolds() throws {
        var text = "## A\nx\n"
        var state = try folded(text, at: "## A")
        _ = edit(&text, &state, replacing: NSRange(location: 0, length: 3), with: "")
        #expect(state.folds.count == 1)
        #expect(state.keepOnly(foldsIn: FoldRanges(text)).count == 1)
        #expect(state.isEmpty)
    }

    @Test func aHeadingThatChangesLevelStaysFolded() throws {
        var text = "## A\nx\n"
        var state = try folded(text, at: "## A")
        _ = edit(&text, &state, replacing: NSRange(location: 0, length: 0), with: "#")
        #expect(state.keepOnly(foldsIn: FoldRanges(text)).isEmpty)
        #expect(hidden(state, in: text) == ["x\n"])
    }

    /// Undo and Redo bring back an earlier version of the note, where its folds fold again just as they were.
    @Test func foldsFromAnEarlierVersionFoldAgainAsTheyWere() throws {
        var text = "## A\nx\n\n## B\ny\n"
        var state = try folded(text, at: "## A")
        // A line typed after the fold stays out of it, so it hides less than its section.
        _ = edit(&text, &state, replacing: NSRange(location: location(of: "\n\n", in: text) + 1, length: 0), with: "novo")
        let earlier = state.folds
        let ranges = FoldRanges(text)
        #expect(FoldState().refoldable(earlier, of: ranges, in: text as NSString) == earlier)
        #expect(hidden(FoldState(earlier), in: text) == ["x\n"])
        // Not again when it's folded just as it was, but in place of a fold of other lines on the same line.
        #expect(state.refoldable(earlier, of: ranges, in: text as NSString).isEmpty)
        let wholeSection = FoldState(ranges.folds.filter { $0.header == earlier.first?.header })
        #expect(hidden(wholeSection, in: text) == ["x\nnovo\n"])
        #expect(wholeSection.refoldable(earlier, of: ranges, in: text as NSString) == earlier)
        // Not when its first line no longer starts a fold of its kind, or its lines are gone.
        let plain = "#2 A\nx\nnovo\n## B\ny\n"
        #expect(FoldState().refoldable(earlier, of: FoldRanges(plain), in: plain as NSString).isEmpty)
        let heading = try #require(earlier.first)
        let asItem = FoldState.Fold(kind: .listItem, header: heading.header, body: heading.body)
        #expect(FoldState().refoldable([asItem], of: ranges, in: text as NSString).isEmpty)
        #expect(FoldState().refoldable(earlier, of: ranges, in: "## A\n" as NSString).isEmpty)
    }

    @Test func storesFoldsByTheLineTheyStartOn() throws {
        let text = "---\na: 1\n---\n# A\nx\r\n- b\r\n  - c\r\n"
        let ranges = FoldRanges(text)
        let state = FoldState(ranges.folds)
        let lines = state.headerLines(in: text as NSString)
        #expect(lines == [3, 5])
        #expect(FoldState(lines: lines, of: ranges, in: text as NSString) == state)
        // A line where nothing folds anymore is left out.
        #expect(FoldState(lines: [4, 5, 40], of: ranges, in: text as NSString).folds.map(\.kind) == [.listItem])
    }

    @Test func countsLinesAsCmarkDoes() {
        #expect(NoteLines.count(in: "") == 1)
        #expect(NoteLines.count(in: "a\nb") == 2)
        #expect(NoteLines.count(in: "a\r\nb\rc\n") == 4)
        #expect(NoteLines.count(in: "a\u{2028}b") == 1)
        #expect(NoteLines.lines(at: [0, 2, 3, 5], in: "a\r\nb\nc") == [0, 0, 1, 2])
    }
}
