import Foundation
import Testing
@testable import VaultKit

struct HighlightTests {
    private func runs(_ note: String) -> [InlineRun] {
        guard case .paragraph(let runs)? = ReadingModel.blocks(for: note).first else { return [] }
        return runs
    }

    private func visible(_ text: String, caret: Int) -> String {
        let hidden = LivePreview.analyze(text).hiddenRanges(for: NSRange(location: caret, length: 0))
        let units = Array(text.utf16).enumerated().filter { index, _ in !hidden.contains { $0.contains(index) } }.map(\.element)
        return String(decoding: units, as: UTF16.self)
    }

    private func highlighted(_ text: String) -> [String] {
        let nsText = text as NSString
        return SyntaxHighlighter.spans(in: text).compactMap { span in
            if case .highlight = span.role { nsText.substring(with: span.range) } else { nil }
        }
    }

    @Test func readingViewHighlightsBetweenMarks() {
        #expect(runs("a ==marked== b") == [
            InlineRun(text: "a "), InlineRun(text: "marked", highlight: .plain), InlineRun(text: " b"),
        ])
        #expect(runs("==**bold** and `code`==") == [
            InlineRun(text: "bold", style: .bold, highlight: .plain), InlineRun(text: " and ", highlight: .plain),
            InlineRun(text: "code", kind: .code, highlight: .plain),
        ])
    }

    @Test func readsTheColorEmoji() {
        #expect(runs("==🔴Important== and ==🟣Idea==") == [
            InlineRun(text: "Important", highlight: .red), InlineRun(text: " and "), InlineRun(text: "Idea", highlight: .purple),
        ])
        #expect(runs("==🟥red== and ==🟦blue== ==🔴\u{FE0F}x==") == [
            InlineRun(text: "red", highlight: .red), InlineRun(text: " and "), InlineRun(text: "blue", highlight: .blue),
            InlineRun(text: " "), InlineRun(text: "x", highlight: .red),
        ])
        // Another emoji is part of the text.
        #expect(runs("==😀 hi==") == [InlineRun(text: "😀 hi", highlight: .plain)])
    }

    @Test(arguments: ["a == b == c", "x ==a", "===a===", "a = = b", "==a ==", "== a==", "`==a==`", "[==a==](b)", "==🔴=="])
    func leavesTextThatIsNoHighlight(_ note: String) {
        #expect(runs(note).allSatisfy { $0.highlight == nil })
        #expect(highlighted(note).isEmpty)
    }

    @Test(arguments: ["==🔴== e \\==esc== fim", "==🔴== x==", "a ==🟢== b ==c"])
    func leavesTheMarksOfAnEmojiAloneUnpaired(_ note: String) {
        #expect(runs(note).allSatisfy { $0.highlight == nil })
        #expect(highlighted(note).isEmpty)
        #expect(visible(note, caret: 0) == note)
    }

    @Test func highlightsWhatComesAfterAnEmojiAlone() {
        let text = "==🔴== e `==não==` e \\==escapado== e ==🟦quadrado=="
        #expect(highlighted(text) == ["quadrado"])
        #expect(runs(text).filter { $0.highlight != nil } == [InlineRun(text: "quadrado", highlight: .blue)])
    }

    @Test func pairsEachClosingMarkWithTheNearestOpening() {
        #expect(runs("==a ==b==") == [InlineRun(text: "==a "), InlineRun(text: "b", highlight: .plain)])
        #expect(runs("a==b==c==d") == [InlineRun(text: "a"), InlineRun(text: "b", highlight: .plain), InlineRun(text: "c==d")])
    }

    @Test func highlightsInHeadingsTablesAndAcrossLines() {
        #expect(ReadingModel.blocks(for: "# A ==b==") == [.heading(level: 1, runs: [InlineRun(text: "A "), InlineRun(text: "b", highlight: .plain)])])
        #expect(highlighted("| ==a== | b |\n| --- | --- |\n| c | ==🟢d== |") == ["a", "d"])
        #expect(highlighted("==one\ntwo==") == ["one\ntwo"])
    }

    @Test func editorHidesTheMarksOffTheCaret() {
        let text = "x ==🔵blue== y"
        #expect(visible(text, caret: 0) == "x blue y")
        #expect(visible(text, caret: 6) == text)
        #expect(highlighted(text) == ["blue"])
        #expect(SyntaxHighlighter.spans(in: text).contains { $0.role == .highlight(.blue) })
    }

    @Test func editorSkipsCommentsFormulasAndCode() {
        #expect(highlighted("%%==a==%% `==b==` $==c==$ ==d==") == ["d"])
    }
}
