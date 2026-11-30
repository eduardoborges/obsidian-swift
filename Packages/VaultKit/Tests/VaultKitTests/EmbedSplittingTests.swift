import Foundation
import Testing
@testable import VaultKit

@Suite struct EmbedSplittingTests {
    let image = Embed(WikiLink(target: "tela.png", isEmbed: true))
    let pdf = Embed(WikiLink(target: "Laudo.pdf", isEmbed: true))

    func items(_ note: String) throws -> [[Block]] {
        guard case .list(let list) = try #require(ReadingModel.blocks(for: note).first) else {
            Issue.record("expected a list")
            return []
        }
        return list.items.map(\.blocks)
    }

    @Test func anEmbedOnTheLineUnderAListItemIsABlock() throws {
        let note = "- **Resultado** · testado em dev\n  ![[tela.png]]\n- Próximo\n"
        #expect(try items(note) == [
            [.paragraph([InlineRun(text: "Resultado", style: .bold), InlineRun(text: " · testado em dev")]), .embed(image)],
            [.paragraph([InlineRun(text: "Próximo")])],
        ])
    }

    @Test func anEmbedBetweenTwoLinesSplitsTheParagraph() {
        let blocks = ReadingModel.blocks(for: "Antes\n![[tela.png]]\nDepois")
        #expect(blocks == [
            .paragraph([InlineRun(text: "Antes")]),
            .embed(image),
            .paragraph([InlineRun(text: "Depois")]),
        ])
    }

    @Test func anImageMidLineStaysInTheText() {
        let blocks = ReadingModel.blocks(for: "Voltou com 63 usuários ![[tela.png|300]] em dev")
        #expect(blocks == [.paragraph([
            InlineRun(text: "Voltou com 63 usuários "),
            InlineRun(text: "tela.png", kind: .embed(Embed(WikiLink(target: "tela.png", alias: "300", isEmbed: true)))),
            InlineRun(text: " em dev"),
        ])])
    }

    @Test func otherEmbedsMidLineSplitTheParagraph() throws {
        #expect(try items("- Laudo: ![[Laudo.pdf]]\n") == [[.paragraph([InlineRun(text: "Laudo:")]), .embed(pdf)]])
        #expect(ReadingModel.blocks(for: "Ver ![[Laudo.pdf]] e depois *isso*") == [
            .paragraph([InlineRun(text: "Ver")]),
            .embed(pdf),
            .paragraph([InlineRun(text: "e depois "), InlineRun(text: "isso", style: .italic)]),
        ])
    }

    @Test func twoImagesOnOneLineStayInline() {
        let blocks = ReadingModel.blocks(for: "![[tela.png]] ![[tela.png]]")
        #expect(blocks == [.paragraph([
            InlineRun(text: "tela.png", kind: .embed(image)),
            InlineRun(text: " "),
            InlineRun(text: "tela.png", kind: .embed(image)),
        ])])
    }

    @Test func splitsTheFirstLinesOfACallout() {
        let blocks = ReadingModel.blocks(for: "> [!note] Fotos\n> ![[tela.png]]\n> Legenda")
        #expect(blocks == [.callout(Callout(
            kind: "note",
            title: [InlineRun(text: "Fotos")],
            blocks: [.embed(image), .paragraph([InlineRun(text: "Legenda")])]
        ))])
    }

    @Test func splitsInsideQuotes() {
        #expect(ReadingModel.blocks(for: "> Veja\n> ![[tela.png]]") == [.quote([.paragraph([InlineRun(text: "Veja")]), .embed(image)])])
    }

    @Test func turnsMarkdownImagesIntoEmbeds() {
        let chart = Embed(markdownDestination: "Anexos/grafico-cargas.png", alt: "Gráfico de cargas")
        #expect(ReadingModel.blocks(for: "![Gráfico de cargas](Anexos/grafico-cargas.png)") == [.embed(chart)])

        let icon = Embed(markdownDestination: "icone.png", alt: "Ícone|32")
        #expect(ReadingModel.blocks(for: "Com ![Ícone|32](icone.png) no meio") == [.paragraph([
            InlineRun(text: "Com "),
            InlineRun(text: "Ícone", kind: .embed(icon)),
            InlineRun(text: " no meio"),
        ])])
        #expect(icon.size == EmbedSize(width: 32))
    }

    @Test func leavesEmbedsInTableCellsInline() throws {
        guard case .table(let table) = try #require(ReadingModel.blocks(for: "| A | B |\n| - | - |\n| ![[tela.png\\|24]] | ![[Laudo.pdf]] |\n").first) else {
            Issue.record("expected a table")
            return
        }
        let sized = Embed(WikiLink(target: "tela.png", alias: "24", isEmbed: true))
        #expect(sized.size == EmbedSize(width: 24))
        #expect(table.rows == [[
            [InlineRun(text: "tela.png", kind: .embed(sized))],
            [InlineRun(text: "Laudo.pdf", kind: .embed(pdf))],
        ]])
    }

    @Test func keepsParagraphsWithoutEmbedsAsTheyWere() {
        #expect(ReadingModel.blocks(for: "Linha um\nlinha dois") == [.paragraph([
            InlineRun(text: "Linha um"),
            InlineRun(text: "\n", kind: .lineBreak),
            InlineRun(text: "linha dois"),
        ])])
    }

    @Test func countsSplitBlocksWhenFindingALine() {
        let note = "Antes\n![[tela.png]]\n\nDepois"
        #expect(ReadingModel.blockIndex(containingLine: 3, in: note) == 2)
    }
}
