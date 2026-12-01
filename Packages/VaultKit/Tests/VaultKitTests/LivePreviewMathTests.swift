import Foundation
import Testing
@testable import VaultKit

@Suite struct LivePreviewMathTests {
    private func range(of piece: String, in text: String) -> NSRange {
        (text as NSString).range(of: piece)
    }

    @Test func anInlineFormulaHidesWholeUntilTheCaretIsInIt() throws {
        let text = "Area $\\pi r^2$ here"
        let preview = LivePreview.analyze(text)
        let formula = range(of: "$\\pi r^2$", in: text)
        #expect(preview.math == [LivePreview.MathSpan(range: formula, source: "\\pi r^2", isDisplay: false, lines: nil, opening: 1)])
        let hidden = try #require(preview.hidden.first { $0.range == formula })
        #expect(hidden.isHidden(for: NSRange(location: 0, length: 0)))
        // Right before or after it, the formula still shows drawn.
        #expect(hidden.isHidden(for: NSRange(location: formula.location, length: 0)))
        #expect(hidden.isHidden(for: NSRange(location: NSMaxRange(formula), length: 0)))
        #expect(!hidden.isHidden(for: NSRange(location: formula.location + 2, length: 0)))
        #expect(preview.math[0].editingCaret == formula.location + 1)
    }

    @Test func markdownInsideAFormulaStaysText() {
        let text = "$a_1 * b_2$ and *c* and $[[no]] #no$"
        let preview = LivePreview.analyze(text)
        #expect(preview.links.isEmpty)
        #expect(!preview.styles.contains { $0.role == .tag || $0.role == .link })
        // Only the emphasis around `c` hides its marks, besides the formulas.
        let marks = preview.hidden.filter { $0.range.length == 1 }.map(\.range)
        let emphasis = range(of: "*c*", in: text)
        #expect(marks == [NSRange(location: emphasis.location, length: 1), NSRange(location: NSMaxRange(emphasis) - 1, length: 1)])
    }

    /// The grid shows what's in the cells, so a formula there gets no widget of its own.
    @Test func aTableTheEditorDrawsKeepsItsFormulas() {
        let text = "| $a$ | b |\n| --- | --- |\n| c | $d$ |\n\n- | $e$ |\n  | --- |\n"
        let preview = LivePreview.analyze(text)
        #expect(preview.math.map(\.source) == ["e"])
        let cell = (text as NSString).range(of: "$a$")
        #expect(!preview.hidden.contains { $0.range == cell })
    }

    @Test func aBlockFoldsUnderItsFirstLine() throws {
        let text = "Intro\n$$\na = b\n\nc = d\n$$\nAfter"
        let preview = LivePreview.analyze(text)
        let block = try #require(preview.math.first)
        let lines = NSRange(location: 6, length: (text as NSString).length - 6 - "After".count)
        #expect(block.lines == lines)
        #expect(block.isDisplay && block.source == "a = b\n\nc = d")
        let hidden = preview.hidden.filter { NSLocationInRange($0.range.location, lines) }
        #expect(hidden.map(\.range) == [NSRange(location: 6, length: 3), NSRange(location: 9, length: lines.length - 3)])
        #expect(hidden.map(\.foldsLines) == [false, true])
        #expect(hidden.allSatisfy { $0.revealRange == lines && $0.revealsAtStart })
        // The text in the block, paragraphs and all, makes no blocks of its own.
        #expect(preview.blocks.isEmpty)
    }

    @Test func aDisplayedFormulaAloneOnItsLineIsABlock() throws {
        let text = "- $$x^2$$\n- text $$y$$ more\n"
        let preview = LivePreview.analyze(text)
        #expect(preview.math.map(\.isAlone) == [true, false])
        #expect(preview.math.first?.lines == NSRange(location: 0, length: 10))
    }

    @Test func aBlockAtTheEndRevealsWithTheCaretAtTheEnd() throws {
        let text = "$$\nx\n$$"
        let preview = LivePreview.analyze(text)
        let opening = try #require(preview.hidden.first { $0.range.location == 0 })
        #expect(opening.revealsAtEnd)
        #expect(!opening.isHidden(for: NSRange(location: (text as NSString).length, length: 0)))
    }

    @Test(arguments: ["Antes\n\n$$\n$$\n\nDepois\n", "Antes\n\n$$\n  \n$$\n", "Antes\n\n$$\n\n", "a $$$$ b\n"])
    func anEmptyFormulaStaysText(text: String) throws {
        let formulas = ParsedNote(text, readsMath: true).math.map { NSRange($0.range, in: text) }
        try #require(!formulas.isEmpty)
        let preview = LivePreview.analyze(text)
        #expect(preview.math.isEmpty)
        #expect(!preview.hidden.contains { hidden in formulas.contains { NSIntersectionRange(hidden.range, $0).length > 0 } })
    }

    @Test func typingInAnEmptyBlockDrawsIt() {
        let text = NSMutableString(string: (1...30).map { "Paragraph \($0)\n\n" }.joined() + "$$\n$$\n\nAfter\n")
        let tracker = LivePreviewTracker(text)
        #expect(tracker.preview.math.isEmpty)
        let location = text.range(of: "$$\n$$").location + 3
        text.insert("x\n", at: location)
        tracker.update(text, after: .init(range: NSRange(location: location, length: 2), changeInLength: 2))
        #expect(tracker.preview == LivePreview.analyze(text as String))
        #expect(tracker.preview.math.map(\.source) == ["x"])
        text.deleteCharacters(in: NSRange(location: location, length: 2))
        tracker.update(text, after: .init(range: NSRange(location: location, length: 0), changeInLength: -2))
        #expect(tracker.preview == LivePreview.analyze(text as String))
        #expect(tracker.preview.math.isEmpty)
    }

    @Test func aSetextUnderlineBelowAFormulaLeavesItAlone() {
        let text = "$$\nx\n$$\n---\n"
        let preview = LivePreview.analyze(text)
        #expect(preview.math.count == 1)
        #expect(!preview.styles.contains { if case .heading = $0.role { true } else { false } })
    }

    @Test func widgetStepsAroundABlock() throws {
        let text = "Above\n$$\nx\n$$\nBelow" as NSString
        let block = try #require(LivePreview.analyze(text as String).math.first)
        #expect(block.exit(forward: true, in: text) == .caret(text.range(of: "Below").location))
        #expect(block.exit(forward: false, in: text) == .caret(5))
        #expect(block.deletionRange(in: text) == block.lines)
        let insertion = block.insertion(in: text)
        #expect(insertion.range.location == text.range(of: "Below").location - 1)
        #expect(insertion.replacement == "\n")
    }

    /// No region starts inside a formula, so typing in a block that spans blank lines re-analyzes all of it.
    @Test func typingInsideABlockReanalyzesTheWholeBlock() throws {
        let text = NSMutableString(string: (1...30).map { "Paragraph \($0)\n\n" }.joined() + "$$\na\n\nb\n\nc\n$$\n" + (31...60).map { "Paragraph \($0)\n\n" }.joined())
        let tracker = LivePreviewTracker(text)
        let location = text.range(of: "\nc\n").location + 1
        text.insert("x", at: location)
        let updated = tracker.update(text, after: .init(range: NSRange(location: location, length: 1), changeInLength: 1))
        try #require(tracker.preview == LivePreview.analyze(text as String))
        #expect(updated.location <= text.range(of: "$$").location)
        #expect(tracker.preview.math.first?.source == "a\n\nb\n\nxc")
    }

    @Test func openingABlockAtTheTopTurnsTheRestIntoTeX() {
        let text = NSMutableString(string: "intro\n\n" + (1...40).map { "- item \($0) with [[Link]]\n" }.joined())
        let tracker = LivePreviewTracker(text)
        text.insert("$$\n", at: 0)
        let updated = tracker.update(text, after: .init(range: NSRange(location: 0, length: 3), changeInLength: 3))
        #expect(updated == NSRange(location: 0, length: text.length))
        #expect(tracker.preview == LivePreview.analyze(text as String))
        #expect(tracker.preview.links.isEmpty)
    }

    /// The tracker reanalyzes from the edit, which may start after a block whose fence or comment lines a full
    /// analysis also has to read as TeX.
    @Test(arguments: [
        ("1. $$%\n   $$\n> a $b\n- [ ] $$x$$\n", 7, "~~~\n"),
        ("$$ a\n---\n%%\n\t$$\ny$ b\n1. $$\n---\n$$ a\n", 31, "\n"),
        ("# H $x$\n$x$ and $y$\n- $$\n- [ ] $$x$$\n\\$$x$$\n   $$\nx$$ x $$\n\nx = 1 $$\n", 18, " "),
    ])
    func theTrackerAgreesNearBlocks(start: String, location: Int, insertion: String) {
        let text = NSMutableString(string: start)
        let tracker = LivePreviewTracker(text)
        text.insert(insertion, at: location)
        let length = (insertion as NSString).length
        tracker.update(text, after: .init(range: NSRange(location: location, length: length), changeInLength: length))
        #expect(tracker.preview == LivePreview.analyze(text as String))
    }

    /// `$$-->` under `<!--` opens a block in one round of the scan, and the next round's parse puts it back in the
    /// HTML comment, so the rounds never agree and what they find may hang on any part of the note. The tracker
    /// then analyzes the whole note, on that edit and the next.
    @Test(arguments: [(5, "x"), (6, "x"), (7, "\n")])
    func theTrackerRereadsANoteWhoseFormulasNeverSettle(location: Int, insertion: String) {
        let text = NSMutableString(string: "<!--\n$$-->\n\nA $x$\n\nB\n\nC $y$\n")
        let tracker = LivePreviewTracker(text)
        for (location, insertion) in [(location, insertion), (text.length, "D $z$\n")] {
            text.insert(insertion, at: location)
            let length = (insertion as NSString).length
            tracker.update(text, after: .init(range: NSRange(location: location, length: length), changeInLength: length))
            #expect(tracker.preview == LivePreview.analyze(text as String))
        }
    }
}
