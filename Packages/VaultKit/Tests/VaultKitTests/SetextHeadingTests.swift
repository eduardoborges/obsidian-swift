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
        let text = "Two\nlines\n---\nlast\n==="
        let nsText = text as NSString
        let spans = SyntaxHighlighter.spans(in: text)
        #expect(spans.filter { $0.role == .heading(level: 2) }.map { nsText.substring(with: $0.range) } == ["Two\nlines\n---\n"])
        #expect(spans.filter { $0.role == .marker }.map { nsText.substring(with: $0.range) } == ["---", "==="])
        #expect(visible(text, caret: 0) == "Two\nlines\n---\nlast\n")
        #expect(LivePreview.analyze(text).blocks.map(\.kind) == [.heading(level: 2), .heading(level: 1)])
    }

    @Test func leavesAtxHeadingsAndRulesAlone() {
        #expect(visible("# Title\n\n---\n", caret: 12) == "Title\n\n---\n")
        #expect(LivePreview.analyze("> Quoted\n> ===").hidden.contains { $0.foldsLines })
    }
}
