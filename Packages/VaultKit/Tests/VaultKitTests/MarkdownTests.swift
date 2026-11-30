import Foundation
import Testing
@testable import VaultKit

@Suite struct ReadingModelTests {
    @Test func dropsTheFrontmatter() {
        let blocks = ReadingModel.blocks(for: "---\ntags: [a]\n---\n# Bem-vindo\n")
        #expect(blocks == [.heading(level: 1, runs: [InlineRun(text: "Bem-vindo")])])
    }

    @Test func keepsWikiLinksWholeAcrossTextNodes() {
        let blocks = ReadingModel.blocks(for: "Comece pelo [[Roteiro do app]] ou [[2026-11-29|diário de hoje]].")
        #expect(blocks == [.paragraph([
            InlineRun(text: "Comece pelo "),
            InlineRun(text: "Roteiro do app", kind: .wikiLink(WikiLink(target: "Roteiro do app"))),
            InlineRun(text: " ou "),
            InlineRun(text: "diário de hoje", kind: .wikiLink(WikiLink(target: "2026-11-29", alias: "diário de hoje"))),
            InlineRun(text: "."),
        ])])
    }

    @Test func flattensNestedStyles() {
        let blocks = ReadingModel.blocks(for: "Use **Cmd+O *já*** e ~~isso~~")
        #expect(blocks == [.paragraph([
            InlineRun(text: "Use "),
            InlineRun(text: "Cmd+O ", style: .bold),
            InlineRun(text: "já", style: [.bold, .italic]),
            InlineRun(text: " e "),
            InlineRun(text: "isso", style: .strikethrough),
        ])])
    }

    @Test func leavesCodeAlone() {
        let blocks = ReadingModel.blocks(for: "E `#inline-code` não, nem `[[inline]]`.\n\n```rust\nlet x = \"#nao-e-tag\";\n```\n")
        #expect(blocks == [
            .paragraph([
                InlineRun(text: "E "),
                InlineRun(text: "#inline-code", kind: .code),
                InlineRun(text: " não, nem "),
                InlineRun(text: "[[inline]]", kind: .code),
                InlineRun(text: "."),
            ]),
            .code(language: "rust", code: "let x = \"#nao-e-tag\";"),
        ])
    }

    @Test func findsTagsInText() {
        let blocks = ReadingModel.blocks(for: "Um leitor de RSS #ideia")
        #expect(blocks == [.paragraph([
            InlineRun(text: "Um leitor de RSS "),
            InlineRun(text: "#ideia", kind: .tag("ideia")),
        ])])
    }

    @Test func turnsALoneEmbedIntoABlock() {
        let blocks = ReadingModel.blocks(for: "![[grafico-cargas.png]]")
        #expect(blocks == [.embed(Embed(WikiLink(target: "grafico-cargas.png", isEmbed: true)))])
    }

    @Test func readsTasks() throws {
        let blocks = ReadingModel.blocks(for: "- [x] Abrir vault\n- [ ] Editor\n- Comum")
        guard case .list(let list) = try #require(blocks.first) else {
            Issue.record("expected a list")
            return
        }
        #expect(list.items.map(\.isDone) == [true, false, nil])
    }

    @Test func readsCallouts() throws {
        let blocks = ReadingModel.blocks(for: "> [!tip] Dica\n> Use **Cmd+O** para trocar.")
        #expect(blocks == [.callout(Callout(
            kind: "tip",
            title: [InlineRun(text: "Dica")],
            blocks: [.paragraph([
                InlineRun(text: "Use "),
                InlineRun(text: "Cmd+O", style: .bold),
                InlineRun(text: " para trocar."),
            ])]
        ))])
    }

    @Test func keepsPlainQuotes() {
        let blocks = ReadingModel.blocks(for: "> só uma citação")
        #expect(blocks == [.quote([.paragraph([InlineRun(text: "só uma citação")])])])
    }

    @Test func readsTables() throws {
        let blocks = ReadingModel.blocks(for: "| Dia | Foco |\n| --- | :-: |\n| Seg | Pernas |\n")
        #expect(blocks == [.table(TableBlock(
            alignments: [.leading, .center],
            header: [[InlineRun(text: "Dia")], [InlineRun(text: "Foco")]],
            rows: [[[InlineRun(text: "Seg")], [InlineRun(text: "Pernas")]]]
        ))])
    }

    @Test func readsEveryNoteInTheSampleVault() throws {
        for file in try VaultScanner.scan(sampleVault).allFiles where file.kind == .note {
            let text = try NoteStore.load(file.url).text
            #expect(text.isEmpty || !ReadingModel.blocks(for: text).isEmpty, "\(file.path)")
        }
    }
}

@Suite struct SyntaxHighlighterTests {
    func spans(_ text: String, _ role: SyntaxSpan.Role) -> [String] {
        let nsText = text as NSString
        return SyntaxHighlighter.spans(in: text)
            .filter { $0.role == role }
            .map { nsText.substring(with: $0.range) }
    }

    @Test func coversWholeNodes() {
        let text = "# Título\n\nUm **forte** e *leve* com `código`."
        #expect(spans(text, .heading(level: 1)) == ["# Título"])
        #expect(spans(text, .strong) == ["**forte**"])
        #expect(spans(text, .emphasis) == ["*leve*"])
        #expect(spans(text, .code) == ["`código`"])
        #expect(spans(text, .marker) == ["#", "**", "**", "*", "*"])
    }

    @Test func mapsOffsetsPastTheFrontmatterAndAccents() {
        let text = "---\ntags: [ação]\n---\nÉ **sério** [[Saúde]] #tag"
        #expect(spans(text, .frontmatter) == ["---\ntags: [ação]\n---\n"])
        #expect(spans(text, .strong) == ["**sério**"])
        #expect(spans(text, .link) == ["[[Saúde]]"])
        #expect(spans(text, .tag) == ["#tag"])
    }

    @Test func handlesEmoji() {
        let text = "📓 **Diário** 🏠 [[Casa]]"
        #expect(spans(text, .strong) == ["**Diário**"])
        #expect(spans(text, .link) == ["[[Casa]]"])
    }

    @Test func skipsObsidianSyntaxInsideCode() {
        let text = "```\n#nao-e-tag [[nao-e-link]]\n```\n`#inline` #sim"
        #expect(spans(text, .tag) == ["#sim"])
        #expect(spans(text, .link).isEmpty)
    }
}
