import Foundation
import Testing
@testable import VaultKit

struct EscapeSyntaxTests {
    private func runs(_ note: String) -> [InlineRun] {
        guard case .paragraph(let runs)? = ReadingModel.blocks(for: note).first else { return [] }
        return runs
    }

    @Test func backslashStopsATagInReadingView() {
        #expect(runs("a \\#tag b") == [InlineRun(text: "a #tag b")])
        #expect(runs("**a** \\#tag #real") == [
            InlineRun(text: "a", style: .bold), InlineRun(text: " #tag "), InlineRun(text: "#real", kind: .tag("real")),
        ])
    }

    @Test func backslashStopsAWikilinkInReadingView() {
        #expect(runs("x \\[[Nota]] y") == [InlineRun(text: "x [[Nota]] y")])
        // An escaped backslash leaves the link alone.
        #expect(runs("x \\\\[[Nota]]") == [InlineRun(text: "x \\"), InlineRun(text: "Nota", kind: .wikiLink(WikiLink(target: "Nota")))])
    }

    @Test func readsEscapesInsideContainersAndAfterEntities() {
        guard case .quote(let quoted)? = ReadingModel.blocks(for: "> &amp; \\#tag").first,
              case .paragraph(let runs)? = quoted.first else {
            Issue.record("no quote")
            return
        }
        #expect(runs == [InlineRun(text: "& #tag")])
        guard case .list(let list)? = ReadingModel.blocks(for: "---\na: 1\n---\n- \\[[Nota]] %%c%% $x$").first,
              case .paragraph(let item)? = list.items.first?.blocks.first else {
            Issue.record("no list")
            return
        }
        // The comment leaves its spaces.
        #expect(item.first == InlineRun(text: "[[Nota]]  "))
    }

    @Test func backslashStopsAHighlightInReadingView() {
        #expect(runs("\\==not== ==yes==") == [InlineRun(text: "==not== "), InlineRun(text: "yes", highlight: .plain)])
    }

    @Test func backslashStopsAFootnoteInReadingView() {
        let blocks = ReadingModel.blocks(for: "x\\^[no] and y\\[^1] z[^1] ^[a \\] b]\n\n[^1]: d")
        #expect(blocks.first == .paragraph([
            InlineRun(text: "x^[no] and y[^1] z"), InlineRun(text: "1", kind: .footnote(FootnoteMark(number: 1, label: "1"))),
            InlineRun(text: " "), InlineRun(text: "2", kind: .footnote(FootnoteMark(number: 2, label: nil))),
        ]))
        guard case .footnotes(let footnotes)? = blocks.last else {
            Issue.record("no footnotes")
            return
        }
        #expect(footnotes.last?.blocks == [.paragraph([InlineRun(text: "a ] b")])])
    }

    @Test func editorSkipsAnEscapedHighlightAndFootnote() {
        let text = "\\==not== ==yes== \\[^1]\n\n[^1]: d"
        let nsText = text as NSString
        let spans = SyntaxHighlighter.spans(in: text)
        #expect(spans.filter { if case .highlight = $0.role { true } else { false } }.map { nsText.substring(with: $0.range) } == ["yes"])
        #expect(spans.filter { $0.role == .footnote }.map(\.range) == [nsText.range(of: "[^1]:").shifted(by: -1)])
        #expect(!LivePreview.analyze(text).hiddenRanges(for: NSRange(location: nsText.length, length: 0)).contains { $0.location < 5 })
    }

    @Test func editorSkipsAnEscapedWikilink() {
        #expect(InlineScanner.matches(in: "\\[[Nota]]").isEmpty)
        #expect(InlineScanner.matches(in: "\\\\[[Nota]]").count == 1)
    }

    @Test func walksTextAgainstItsSource() {
        #expect(ReadingModel.escapedOffsets(in: "a #b [c", source: "a \\#b \\[c") == [2, 5])
        #expect(ReadingModel.escapedOffsets(in: "é & #x", source: "é &amp; \\#x") == [5])
        #expect(ReadingModel.escapedOffsets(in: "&nada; #x", source: "&nada; \\#x") == [7])
    }
}

private extension NSRange {
    func shifted(by delta: Int) -> NSRange {
        NSRange(location: location, length: length + delta)
    }
}
