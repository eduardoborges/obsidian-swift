import Foundation
import Testing
@testable import VaultKit

@Suite struct LivePreviewEmbedTests {
    func embeds(_ text: String) -> [LivePreview.EmbedSpan] {
        LivePreview.analyze(text).embeds
    }

    func source(_ span: LivePreview.EmbedSpan, in text: String) -> String {
        (text as NSString).substring(with: span.range)
    }

    /// The text left visible with the caret at `caret`.
    func visible(_ text: String, caret: Int) -> String {
        let hidden = LivePreview.analyze(text).hiddenRanges(for: NSRange(location: caret, length: 0))
        let nsText = text as NSString
        return (0..<nsText.length)
            .filter { index in !hidden.contains { $0.contains(index) } }
            .map { nsText.substring(with: NSRange(location: $0, length: 1)) }
            .joined()
    }

    /// Most of the vault's PDFs are embedded after a label, as in `Laudo: ![[exame.pdf]]`.
    @Test func showsAFileInTheMiddleOfALineUnderTheLine() throws {
        let text = "- Laudo: ![[exame.pdf]]\n  ![[manual.pdf]]\n\nVeja ![[demo.mp4]], ![[Outra nota]], ![[foto.png]] e ![[dados.csv]]."
        let spans = embeds(text)
        let kinds: [EmbedKind] = [.pdf, .pdf, .video, .note, .image, .other]
        try #require(spans.count == kinds.count)
        #expect(zip(spans, kinds).map { $0.placement(for: $1) } == [.belowLine, .block, .belowLine, .belowLine, .inline, .inline])
        #expect(spans[0].listDepth == 0)
    }

    @Test func findsAnEmbedAloneOnItsLine() throws {
        let text = "Antes\n\n![[paisagem.png|300]]\n\nDepois"
        let span = try #require(embeds(text).first)
        #expect(source(span, in: text) == "![[paisagem.png|300]]")
        #expect(span.embed == Embed(WikiLink(target: "paisagem.png", alias: "300", isEmbed: true)))
        #expect(span.embed.size == EmbedSize(width: 300))
        #expect(span.isAlone)
        #expect(span.lines == (text as NSString).lineRange(for: span.range))
        #expect(span.listDepth == nil)
    }

    /// Most embeds in a daily note sit on the line under a list item, indented to its text.
    @Test func findsAnEmbedOnTheLineUnderAListItem() throws {
        let text = "- **Resultado** · tela nova\n  ![[tela.png]]\n- Outro\n  - Aninhado\n    ![[detalhe.png]]\n"
        let spans = embeds(text)
        #expect(spans.map { source($0, in: text) } == ["![[tela.png]]", "![[detalhe.png]]"])
        #expect(spans.map(\.isAlone) == [true, true])
        #expect(spans.map(\.listDepth) == [0, 1])
    }

    @Test(arguments: [
        "> ![[icone.png]]\n", "> [!note] Foto\n> ![[icone.png]]\n", "- ![[icone.png]]\n", "- [ ] ![[icone.png]]\n",
        "1. ![[icone.png]]\n", "  ![[icone.png]]  \n", "- a\n\t![[icone.png]]\n", "texto\n![[icone.png]]", "a\r\n![[icone.png]]\r\nb",
    ])
    func countsListAndQuoteMarksAsNothingBeforeAnEmbed(text: String) throws {
        let span = try #require(embeds(text).first)
        #expect(span.isAlone)
    }

    @Test(arguments: [
        "Ícone ![[icone.png|20]] no meio\n", "Laudo: ![[exame.pdf]]\n", "![[a.png]] ![[b.png]]\n", "-![[icone.png]]\n",
        "# ![[icone.png]]\n", "| a | ![[icone.png\\|24]] |\n", "![[icone.png]] e texto\n",
    ])
    func findsAnEmbedInTheMiddleOfALine(text: String) throws {
        let spans = embeds(text)
        #expect(!spans.isEmpty)
        #expect(spans.allSatisfy { !$0.isAlone })
    }

    @Test func findsMarkdownImagesWithTheirSize() throws {
        let text = "Ícone ![Ícone|24](Anexos/icone.png) no meio.\n\n![paisagem|200](paisagem.png)\n\n![sem destino]()\n"
        let spans = embeds(text)
        #expect(spans.map { source($0, in: text) } == ["![Ícone|24](Anexos/icone.png)", "![paisagem|200](paisagem.png)"])
        #expect(spans.map(\.embed) == [
            Embed(markdownDestination: "Anexos/icone.png", alt: "Ícone|24"),
            Embed(markdownDestination: "paisagem.png", alt: "paisagem|200"),
        ])
        #expect(spans.map(\.embed.size) == [EmbedSize(width: 24), EmbedSize(width: 200)])
        #expect(spans.map(\.isAlone) == [false, true])
    }

    @Test func leavesEmbedsInCodeAlone() {
        let text = "```\n![[icone.png]]\n```\n`![[a.png]]` e ![b](c.png)\n"
        #expect(embeds(text).map { source($0, in: text) } == ["![b](c.png)"])
    }

    @Test func placesTheCaretAroundAnEmbed() throws {
        let text = "- Item\n  ![[tela.png]]\n- Ícone ![[icone.png|20]] no meio\n" as NSString
        let spans = embeds(text as String)
        let block = try #require(spans.first)
        let inline = try #require(spans.last)

        #expect(block.caretBefore(in: text) == text.range(of: "- Item").length)
        #expect(block.caretAfter == text.range(of: "- Ícone").location)
        #expect(text.substring(from: block.editingCaret).hasPrefix("]]\n"))
        #expect(inline.caretBefore(in: text) == inline.range.location)
        #expect(inline.caretAfter == NSMaxRange(inline.range))
        #expect(text.substring(from: inline.editingCaret).hasPrefix("]] no meio"))

        let markdown = try #require(embeds("Veja ![alt](a.png) aqui").first)
        #expect(markdown.editingCaret == NSMaxRange(markdown.range) - 1)
    }

    /// Types `typed` the way the editor does with the embed's widget selected.
    func type(_ typed: String, at embed: String, in text: String) throws -> (text: String, embeds: [LivePreview.EmbedSpan]) {
        let span = try #require(embeds(text).first { source($0, in: text) == embed })
        let edit = span.insertion(in: text as NSString)
        let opened = (text as NSString).replacingCharacters(in: edit.range, with: edit.replacement) as NSString
        let caret = try #require(edit.caret)
        let typed = opened.replacingCharacters(in: NSRange(location: caret, length: 0), with: typed)
        return (typed, embeds(typed))
    }

    /// Text typed with a block selected goes on a line of its own under it, inside the same list item or quote.
    @Test func typesUnderASelectedBlock() throws {
        let underItem = try type("x", at: "![[x.png]]", in: "- A\n  ![[x.png]]\n- B\n")
        #expect(underItem.text == "- A\n  ![[x.png]]\n  x\n- B\n")
        #expect(underItem.embeds.map(\.isAlone) == [true])

        let stacked = try type("x", at: "![[x.png]]", in: "- A\n  ![[x.png]]\n  ![[y.png]]\n- B\n")
        #expect(stacked.text == "- A\n  ![[x.png]]\n  x\n  ![[y.png]]\n- B\n")
        #expect(stacked.embeds.map(\.isAlone) == [true, true])

        #expect(try type("x", at: "![[x.png]]", in: "Texto\n![[x.png]]").text == "Texto\n![[x.png]]\nx")
        #expect(try type("x", at: "![[x.png]]", in: "- [x] ![[x.png]]\r\n- B").text == "- [x] ![[x.png]]\r\n- [ ] x\r\n- B")
        #expect(try type("x", at: "![[x.png]]", in: "> ![[x.png]]   \n").text == "> ![[x.png]]   \n> x\n")
        #expect(try type("x", at: "![[x.png]]", in: "Ícone ![[x.png]] aqui").text == "Ícone ![[x.png]]x aqui")
    }

    /// The arrow keys leave a selected block for the text around it, or select the block next to it.
    @Test func leavesASelectedBlock() throws {
        let text = "---\ntags: diario\n---\n![[a.png]]\n- Item\n  ![[b.png]]\n  ![[c.png]]\n- Fim\n![[d.png]]" as NSString
        let spans = embeds(text as String)
        let blocks = spans.filter(\.isAlone)
        #expect(blocks.count == 4)
        let (a, b, c, d) = (spans[0], spans[1], spans[2], spans[3])

        #expect(a.exit(forward: true, in: text, blocks: blocks) == .caret(text.range(of: "- Item").location))
        #expect(a.exit(forward: false, in: text, blocks: blocks) == .none)
        #expect(b.exit(forward: true, in: text, blocks: blocks) == .block(c.range))
        #expect(c.exit(forward: false, in: text, blocks: blocks) == .block(b.range))
        #expect(b.exit(forward: false, in: text, blocks: blocks) == .caret(NSMaxRange(text.range(of: "- Item"))))
        #expect(c.exit(forward: true, in: text, blocks: blocks) == .caret(text.range(of: "- Fim").location))
        #expect(d.exit(forward: true, in: text, blocks: blocks) == .none)
        #expect(embeds("![[a.png]]\nTexto")[0].exit(forward: false, in: "![[a.png]]\nTexto", blocks: []) == .none)

        // Esc tries forward, then backward, and stays put when neither is text.
        let stacked = "---\ntags: diario\n---\n![[a.png]]\n![[b.png]]\n" as NSString
        let stackedBlocks = embeds(stacked as String)
        #expect(stackedBlocks[0].exit(forward: true, in: stacked, blocks: stackedBlocks) == .block(stackedBlocks[1].range))
        #expect(stackedBlocks[0].exit(forward: false, in: stacked, blocks: stackedBlocks) == .none)

        let inline = try #require(embeds("Ícone ![[x.png]] aqui").first)
        #expect(inline.exit(forward: true, in: "Ícone ![[x.png]] aqui", blocks: blocks) == .caret(NSMaxRange(inline.range)))
        #expect(inline.exit(forward: false, in: "Ícone ![[x.png]] aqui", blocks: blocks) == .caret(inline.range.location))
    }

    @Test func deletesABlockWithItsLine() throws {
        let text = "- Item\n  ![[tela.png]]\n- ![[outra.png]]\n- Ícone ![[icone.png]] no meio\n" as NSString
        let spans = embeds(text as String)
        #expect(spans.map { text.substring(with: $0.deletionRange(in: text)) } == ["  ![[tela.png]]\n", "![[outra.png]]", "![[icone.png]]"])
    }

    /// A line left with only its quote marks would show as an empty line in the quote or callout.
    @Test func deletesABlockInAQuoteWithItsLine() throws {
        let text = "> [!tip] Captura\n> ![[icone.png]]\n\n> - Item\n>   ![[tela.png]]\n> - ![[outra.png]]\n" as NSString
        let spans = embeds(text as String)
        #expect(spans.map { text.substring(with: $0.deletionRange(in: text)) } == ["> ![[icone.png]]\n", ">   ![[tela.png]]\n", "![[outra.png]]"])
    }

    @Test func aBlockOnTheFirstLineHasNoLineAbove() throws {
        let text = "![[tela.png]]\nDepois" as NSString
        let span = try #require(embeds(text as String).first)
        #expect(span.caretBefore(in: text) == 0)
        #expect(span.caretAfter == text.range(of: "Depois").location)
    }

    @Test func showsAnEmbedInALineOnlyWithTheCaretInside() throws {
        let text = "Ícone ![[icone.png|20]] no meio"
        let span = try #require(embeds(text).first)
        #expect(visible(text, caret: 0) == "Ícone  no meio")
        #expect(visible(text, caret: span.caretBefore(in: text as NSString)) == "Ícone  no meio")
        #expect(visible(text, caret: span.caretAfter) == "Ícone  no meio")
        #expect(visible(text, caret: span.editingCaret) == text)
    }

    /// A block shows its text with the caret anywhere on its line, so the caret never sits beside the picture.
    @Test func showsABlockWithTheCaretOnItsLine() throws {
        let text = "- Item\n  ![[tela.png]]\nDepois"
        let nsText = text as NSString
        let span = try #require(embeds(text).first)
        let hidden = "Item\n  \nDepois"
        #expect(visible(text, caret: span.caretBefore(in: nsText)) == hidden)
        #expect(visible(text, caret: span.caretAfter) == hidden)
        #expect(visible(text, caret: nsText.range(of: "  ![[").location) == "Item\n  ![[tela.png]]\nDepois")
        #expect(visible(text, caret: span.editingCaret) == "Item\n  ![[tela.png]]\nDepois")
        #expect(visible(text, caret: NSMaxRange(span.range)) == "Item\n  ![[tela.png]]\nDepois")
    }

    /// While an accent is composed, the editor doesn't restyle, so its widgets find their embeds through the edits
    /// since the last analysis.
    @Test func findsAnEmbedThroughTheEditsOfAComposition() throws {
        let before = "- Item\n  ![[tela.png]]\n"
        let span = try #require(embeds(before).first)
        let caret = (before as NSString).range(of: "Item").location
        let marked = LivePreviewTracker.Edit(range: NSRange(location: caret, length: 1), changeInLength: 1)
        let replaced = LivePreviewTracker.Edit(range: NSRange(location: caret, length: 1), changeInLength: 0)

        let after = "- ´Item\n  ![[tela.png]]\n" as NSString
        let location = marked.map(NSRange(location: span.range.location, length: 0)).location
        #expect(after.substring(from: location).hasPrefix("![[tela.png]]"))
        let composed = marked.followed(by: replaced).map(NSRange(location: span.range.location, length: 0)).location
        #expect(composed == location)
    }

    @Test func hidesAMarkdownImageWithItsAltText() throws {
        let text = "Veja ![um *ícone*|24](Anexos/icone.png) aqui"
        #expect(visible(text, caret: 0) == "Veja  aqui")
        let span = try #require(embeds(text).first)
        #expect(visible(text, caret: span.editingCaret) == text)
    }
}
