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
            blocks: [.embed(image), .paragraph([InlineRun(text: "Legenda")])],
            line: 0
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

    @Test func findsALineInsideASplitParagraph() {
        let note = "---\ntags: [a]\n---\nAntes\n![[tela.png]]\nDepois\nMais\n\n# H\n"
        let index = { ReadingModel.blockIndex(containingLine: $0, in: note) }
        #expect([3, 4, 5, 6, 8].map(index) == [0, 1, 2, 2, 3])
    }

    @Test func leavesAParagraphWithoutBlockEmbedsAsItIs() {
        let runs = [InlineRun(text: " a "), InlineRun(text: "tela.png", kind: .embed(image)), InlineRun(text: " b")]
        #expect(ReadingModel.paragraphBlocks(runs) == [.paragraph(runs)])
        #expect(ReadingModel.paragraphBlocks([]) == [.paragraph([])])
    }

    @Test func aParagraphThatStartsWithAnEmbedHasNoTextBlockBeforeIt() {
        let note = "![[tela.png]]\nDepois\n"
        #expect([0, 1].map { ReadingModel.blockIndex(containingLine: $0, in: note) } == [0, 1])
    }

    @Test func readsEveryCaseInTheFixtureNote() throws {
        let path = "Imagens e anexos.md"
        let blocks = ReadingModel.blocks(for: try NoteStore.load(sampleVault.appending(path: path)).text)
        var blockEmbeds: [Embed] = []
        var inlineEmbeds: [Embed] = []
        collectEmbeds(in: blocks, blocks: &blockEmbeds, inline: &inlineEmbeds)

        #expect(blockEmbeds.map(\.displayText) == [
            "paisagem.png", "paisagem.png", "paisagem.png", "paisagem.png", "exame.pdf", "animacao.gif", "icone.png",
            "Transparência", "Duna", "Duna › Duna", "Leituras.base", "faltando.png", "sumiu.pdf",
        ])
        #expect(blockEmbeds.map(\.size) == [
            nil, EmbedSize(width: 320), EmbedSize(width: 240, height: 80), EmbedSize(width: 360), nil, nil, nil,
            EmbedSize(width: 200), nil, nil, nil, nil, nil,
        ])
        #expect(inlineEmbeds.map(\.displayText) == ["icone.png", "Ícone", "paisagem", "icone.png", "exame.pdf"])

        let resolver = LinkResolver(tree: try VaultScanner.scan(sampleVault))
        let missing = (blockEmbeds + inlineEmbeds).filter { $0.remoteURL == nil && resolver.resolve($0, from: path) == nil }
        #expect(missing.map(\.linkText) == ["![[faltando.png]]", "![[sumiu.pdf]]"])
    }

    @Test func listsEveryEmbedInReadingOrder() throws {
        let text = try NoteStore.load(sampleVault.appending(path: "Imagens e anexos.md")).text
        #expect(ReadingModel.embeds(in: ReadingModel.blocks(for: text)).map(\.displayText) == [
            "paisagem.png", "paisagem.png", "paisagem.png", "paisagem.png", "icone.png", "exame.pdf", "animacao.gif",
            "icone.png", "Ícone", "paisagem", "Transparência", "icone.png", "exame.pdf", "Duna", "Duna › Duna",
            "Leituras.base", "faltando.png", "sumiu.pdf",
        ])
        #expect(ReadingModel.embeds(in: ReadingModel.blocks(for: "> [!tip] Veja ![[a.png]]\n> texto\n")).map(\.displayText) == ["a.png"])
    }

    private func collectEmbeds(in blocks: [Block], blocks blockEmbeds: inout [Embed], inline inlineEmbeds: inout [Embed]) {
        func addRuns(_ runs: [InlineRun]) {
            for run in runs {
                if case .embed(let embed) = run.kind { inlineEmbeds.append(embed) }
            }
        }
        for block in blocks {
            switch block {
            case .embed(let embed), .foundInEmbed(let embed, _, _): blockEmbeds.append(embed)
            case .paragraph(let runs), .heading(_, let runs): addRuns(runs)
            case .list(let list): list.items.forEach { collectEmbeds(in: $0.blocks, blocks: &blockEmbeds, inline: &inlineEmbeds) }
            case .quote(let children): collectEmbeds(in: children, blocks: &blockEmbeds, inline: &inlineEmbeds)
            case .callout(let callout): collectEmbeds(in: callout.blocks, blocks: &blockEmbeds, inline: &inlineEmbeds)
            case .table(let table): (table.header + table.rows.flatMap { $0 }).forEach(addRuns)
            case .anchored(_, let block): collectEmbeds(in: [block], blocks: &blockEmbeds, inline: &inlineEmbeds)
            case .footnotes(let footnotes): footnotes.forEach { collectEmbeds(in: $0.blocks, blocks: &blockEmbeds, inline: &inlineEmbeds) }
            case .details(let summary, let children, _):
                addRuns(summary)
                collectEmbeds(in: children, blocks: &blockEmbeds, inline: &inlineEmbeds)
            case .code, .rule, .html, .math, .found: break
            }
        }
    }
}
