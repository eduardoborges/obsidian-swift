import Foundation
import Testing
@testable import VaultKit

@Suite struct CalloutTests {
    @Test(arguments: [("> [!tip] Dica", nil), ("> [!tip]+ Dica", CalloutFold.open), ("> [!TODO]- Pendente", CalloutFold.folded)])
    func editorKeepsTheFoldSign(line: String, fold: CalloutFold?) throws {
        let block = try #require(LivePreview.analyze(line + "\n> corpo").blocks.first)
        #expect(block.kind == .callout(kind: line.contains("TODO") ? "todo" : "tip", fold: fold))
    }

    @Test func editorHidesTheSignWithTheType() {
        let text = "> [!faq]- Pergunta\n> Resposta"
        let hidden = LivePreview.analyze(text).hiddenRanges(for: NSRange(location: 0, length: 0))
        let visible = (0..<(text as NSString).length).filter { index in !hidden.contains { $0.contains(index) } }
        #expect(visible.map { (text as NSString).substring(with: NSRange(location: $0, length: 1)) }.joined() == "Pergunta\nResposta")
    }

    @Test func readingViewKeepsTheFoldSign() {
        let blocks = ReadingModel.blocks(for: "> [!question]- Como?\n> Assim.")
        #expect(blocks == [.callout(Callout(
            kind: "question", title: [InlineRun(text: "Como?")], blocks: [.paragraph([InlineRun(text: "Assim.")])], fold: .folded, line: 0
        ))])
        guard case .callout(let open) = ReadingModel.blocks(for: "> [!note]+\n> Texto").first else {
            Issue.record("expected a callout")
            return
        }
        #expect(open.fold == .open)
        #expect(open.title.isEmpty)
    }

    /// The frontmatter moves the lines of what's inside a callout, which mustn't lose its sign on the way.
    @Test func aNoteWithFrontmatterKeepsTheSign() {
        let blocks = ReadingModel.blocks(for: "---\ntags: a\n---\n> [!todo]- Hoje\n> - [ ] tarefa")
        guard case .callout(let callout) = blocks.first else {
            Issue.record("expected a callout")
            return
        }
        #expect(callout.fold == .folded)
        guard case .list(let list) = callout.blocks.first else {
            Issue.record("expected a list")
            return
        }
        #expect(list.items.first?.line == 4)
    }

    /// The text left visible with the caret at the start.
    func visible(_ text: String) -> String {
        let hidden = LivePreview.analyze(text).hiddenRanges(for: NSRange(location: 0, length: 0))
        let nsText = text as NSString
        return (0..<nsText.length).filter { index in !hidden.contains { $0.contains(index) } }
            .map { nsText.substring(with: NSRange(location: $0, length: 1)) }.joined()
    }

    @Test func aCalloutInsideAnotherIsABlockOfItsOwn() {
        let text = "> [!note] Fora\n> texto\n> > [!todo]- Dentro\n> > item\n>\n> fim\n"
        let blocks = LivePreview.analyze(text).blocks
        let nsText = text as NSString
        #expect(blocks.map(\.kind) == [.callout(kind: "note"), .callout(kind: "todo", fold: .folded)])
        #expect(blocks.map(\.depth) == [0, 1])
        #expect(blocks.map { nsText.substring(with: $0.range) } == [text, "> > [!todo]- Dentro\n> > item\n"])
        #expect(nsText.substring(with: blocks[1].markerRange) == "> > [!todo]- ")
        #expect(visible(text) == "Fora\ntexto\nDentro\nitem\n\nfim\n")
    }

    @Test func nestsAtAnyDepth() {
        let text = "> [!info] Um\n> > [!tip] Dois\n> > > [!bug] Três\n> > > corpo\n"
        let callouts = LivePreview.analyze(text).blocks.filter { if case .callout = $0.kind { true } else { false } }
        #expect(callouts.map(\.depth) == [0, 1, 2])
        #expect(visible(text) == "Um\nDois\nTrês\ncorpo\n")
    }

    /// A quote whose first line is already the nested callout's is a plain quote around it.
    @Test func aQuoteThatOpensWithANestedCalloutIsNotOne() {
        let text = "> > [!tip] Só dentro\n> > corpo\n"
        let blocks = LivePreview.analyze(text).blocks
        #expect(blocks.map(\.kind) == [.quote, .callout(kind: "tip")])
        // The caret on the first line shows the outer quote's `>` there. The callout's type never shows.
        #expect(visible(text) == "> > Só dentro\ncorpo\n")
    }

    @Test func aPlainQuoteInsideAnotherNests() {
        let blocks = LivePreview.analyze("> fora\n> > dentro\n").blocks
        #expect(blocks.map(\.kind) == [.quote, .quote])
        #expect(blocks.map(\.depth) == [0, 1])
    }

    @Test func backspaceAfterANestedCalloutsTypeLeavesItsQuote() {
        let text = "> > [!todo]- Dentro"
        let caret = ("> > [!todo]- " as NSString).length
        #expect(EditingRules.deleteBackward(in: text, at: caret) == TextEdit(range: NSRange(location: 4, length: 9), replacement: "", caret: 4))
        #expect(EditingRules.newline(in: text, at: (text as NSString).length)?.replacement == "\n> > ")
    }
}
