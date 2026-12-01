import Foundation
import Testing
@testable import VaultKit

struct SetextHeadingTests {
    private func visible(_ text: String, caret: Int) -> String {
        let hidden = LivePreview.analyze(text).hiddenRanges(for: NSRange(location: caret, length: 0))
        let nsText = text as NSString
        return (0..<nsText.length)
            .filter { index in !hidden.contains { $0.contains(index) } }
            .map { nsText.substring(with: NSRange(location: $0, length: 1)) }
            .joined()
    }

    @Test func hidesTheUnderlineOffTheCaret() {
        let text = "Title\n=====\n\nSub\n---\n\nText"
        let end = (text as NSString).length
        #expect(visible(text, caret: end) == "Title\n\nSub\n\nText")
        #expect(visible(text, caret: 0) == "Title\n=====\n\nSub\n\nText")
        #expect(visible(text, caret: 14) == "Title\n\nSub\n---\n\nText")
        let underline = LivePreview.analyze(text).hidden.first { (text as NSString).substring(with: $0.range) == "=====\n" }
        #expect(underline?.foldsLines == true)
        #expect(underline?.revealRange == NSRange(location: 0, length: 12))
    }

    @Test func stylesTheTitleAndDimsTheUnderline() {
        let text = "Title\n---\nlast\n==="
        let nsText = text as NSString
        let spans = SyntaxHighlighter.spans(in: text)
        #expect(spans.filter { $0.role == .heading(level: 2) }.map { nsText.substring(with: $0.range) } == ["Title\n---\n"])
        #expect(spans.filter { $0.role == .marker }.map { nsText.substring(with: $0.range) } == ["---", "==="])
        #expect(visible(text, caret: 0) == "Title\n---\nlast\n")
        #expect(LivePreview.analyze(text).blocks.map(\.kind) == [.heading(level: 2), .heading(level: 1)])
    }

    /// Obsidian takes an underline only right under a paragraph's first line.
    @Test func readsAnUnderlineUnderALongerParagraphAsARuleOrText() {
        let text = "Nome: X\nData: Y\n---\n\nOne\nTwo\n===\n"
        let preview = LivePreview.analyze(text)
        #expect(preview.blocks.map(\.kind) == [.rule])
        #expect(!SyntaxHighlighter.spans(in: text).contains { if case .heading = $0.role { true } else { false } })
        #expect(NoteOutline.headings(in: text).isEmpty)
        #expect(ReadingModel.blocks(for: text) == [
            .paragraph([InlineRun(text: "Nome: X"), InlineRun(text: "\n", kind: .lineBreak), InlineRun(text: "Data: Y")]),
            .rule,
            .paragraph([
                InlineRun(text: "One"), InlineRun(text: "\n", kind: .lineBreak), InlineRun(text: "Two"),
                InlineRun(text: "\n", kind: .lineBreak), InlineRun(text: "==="),
            ]),
        ])
        #expect(ReadingModel.blocks(for: "a\nb\n--") == [.paragraph([
            InlineRun(text: "a"), InlineRun(text: "\n", kind: .lineBreak), InlineRun(text: "b"),
            InlineRun(text: "\n", kind: .lineBreak), InlineRun(text: "--"),
        ])])
    }

    @Test func readsAnUnderlineAgainOnceTheOneAboveIsText() {
        let text = "a\nb\n===\n---\n"
        #expect(LivePreview.analyze(text).blocks.map(\.kind) == [.rule])
        #expect(ReadingModel.blocks(for: text).last == .rule)
    }

    @Test func readsTheDashesUnderAFootnoteDefinitionAsARule() {
        let text = "Body[^1]\n\n[^1]: https://example.com\n---\nAfter rule\n"
        #expect(NoteOutline.headings(in: text).isEmpty)
        #expect(NoteMetadata(text: text).headings.isEmpty)
        #expect(LivePreview.analyze(text).blocks.map(\.kind) == [.rule])
    }

    @Test func leavesAtxHeadingsAndRulesAlone() {
        #expect(visible("# Title\n\n---\n", caret: 12) == "Title\n\n---\n")
        #expect(LivePreview.analyze("> Quoted\n> ===").hidden.contains { $0.foldsLines })
    }
}
