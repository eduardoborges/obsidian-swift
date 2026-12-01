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

    @Test func keepsPunctuationAsTyped() {
        let blocks = ReadingModel.blocks(for: "Ver [[Treino \"novo\"]]. Ela disse \"oi\" -- e... 'x' --- fim")
        #expect(blocks == [.paragraph([
            InlineRun(text: "Ver "),
            InlineRun(text: "Treino \"novo\"", kind: .wikiLink(WikiLink(target: "Treino \"novo\""))),
            InlineRun(text: ". Ela disse \"oi\" -- e... 'x' --- fim"),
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
            ])],
            line: 0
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

    @Test func linksBareURLs() {
        let blocks = ReadingModel.blocks(for: "PR: https://github.com/o/r/pull/1 e www.obsidian.md.")
        #expect(blocks == [.paragraph([
            InlineRun(text: "PR: "),
            InlineRun(text: "https://github.com/o/r/pull/1", kind: .link(destination: "https://github.com/o/r/pull/1")),
            InlineRun(text: " e "),
            InlineRun(text: "www.obsidian.md", kind: .link(destination: "http://www.obsidian.md")),
            InlineRun(text: "."),
        ])])
    }

    @Test func leavesURLsInCodeLinksAndHTMLAlone() {
        let blocks = ReadingModel.blocks(for: "`https://a.com` [PR](https://b.com) <https://c.com> <a href=\"https://d.com\">d</a>")
        #expect(blocks == [.paragraph([
            InlineRun(text: "https://a.com", kind: .code),
            InlineRun(text: " "),
            InlineRun(text: "PR", kind: .link(destination: "https://b.com")),
            InlineRun(text: " "),
            InlineRun(text: "https://c.com", kind: .link(destination: "https://c.com")),
            InlineRun(text: " "),
            InlineRun(text: "d", kind: .link(destination: "https://d.com")),
        ])])
        #expect(ReadingModel.blocks(for: "```\nhttps://e.com\n```") == [.code(language: nil, code: "https://e.com")])
    }

    @Test func scansInlineHTMLWithTheTextAroundIt() {
        #expect(ReadingModel.blocks(for: "[[Nota|<b>x</b>]] depois") == [.paragraph([
            InlineRun(text: "<b>x</b>", kind: .wikiLink(WikiLink(target: "Nota", alias: "<b>x</b>"))),
            InlineRun(text: " depois"),
        ])])
        // Right after a tag's `>`, as in the editor, neither is at the start of a word.
        #expect(ReadingModel.blocks(for: "<mark>#tag</mark> x<br>www.x.com") == [.paragraph([
            InlineRun(text: "#tag", highlight: .plain), InlineRun(text: " x"), InlineRun(text: "\n", kind: .lineBreak), InlineRun(text: "www.x.com"),
        ])])
    }

    @Test func dropsInlineCommentsWithTheLinksInThem() {
        let blocks = ReadingModel.blocks(for: "Antes %%nota [[Link]] #tag https://x.com [a](b)%% depois %%outra%%.")
        #expect(blocks == [.paragraph([InlineRun(text: "Antes  depois .")])])
    }

    @Test func dropsABlockCommentAcrossBlankLines() {
        let note = "Antes\n\n%%\nRegras:\n\n- [[Link]]\n# Não é título\n%%\nDepois"
        #expect(ReadingModel.blocks(for: note) == [.paragraph([InlineRun(text: "Antes")]), .paragraph([InlineRun(text: "Depois")])])
    }

    @Test func showsWhatFollowsTheCommentOnItsClosingLine() {
        let note = "%% começa\naqui %% e segue"
        #expect(ReadingModel.blocks(for: note) == [.paragraph([InlineRun(text: "e segue")])])
    }

    @Test func anUnclosedCommentHidesTheRestOfTheNote() {
        let note = "Antes\n\n%% rascunho\n\n# Título\nfim"
        #expect(ReadingModel.blocks(for: note) == [.paragraph([InlineRun(text: "Antes")])])
    }

    @Test func dropsTheCommentATemplateOpensWith() {
        let note = "---\ntitulo: x\n---\n%% data: vencimento. Detalhes em [[Tributos]]. %%\n\n# Guia\n"
        #expect(ReadingModel.blocks(for: note) == [.heading(level: 1, runs: [InlineRun(text: "Guia")])])
    }

    @Test func keepsPercentSignsInCodeAndOnLinesThatDontCloseThem() {
        let note = "Tire o bloco `%% ... %%` antes.\n\n```\n%% não é comentário\n```\n\n50%% off\nsó um %% aqui\n\n\\%%escapado%%"
        #expect(ReadingModel.blocks(for: note) == [
            .paragraph([InlineRun(text: "Tire o bloco "), InlineRun(text: "%% ... %%", kind: .code), InlineRun(text: " antes.")]),
            .code(language: nil, code: "%% não é comentário"),
            .paragraph([InlineRun(text: "50%% off"), InlineRun(text: "\n", kind: .lineBreak), InlineRun(text: "só um %% aqui")]),
            .paragraph([InlineRun(text: "%%escapado%%")]),
        ])
    }

    @Test func aLineWithAnotherPercentSignOpensNoBlockComment() {
        let note = "%% 50% pronto\n# Título\n\n%%\noculto\n%%\nfim"
        #expect(ReadingModel.blocks(for: note) == [
            .paragraph([InlineRun(text: "%% 50% pronto")]),
            .heading(level: 1, runs: [InlineRun(text: "Título")]),
            .paragraph([InlineRun(text: "fim")]),
        ])
    }

    @Test(arguments: ["> %% nota\n> mais %%\n> texto", "- %% nota\n  mais %% texto", "1. %%nota\n%% texto"])
    func aCommentCanOpenAfterAQuoteOrListMarker(note: String) {
        let shown = "\(ReadingModel.blocks(for: note))"
        #expect(shown.contains("texto"))
        #expect(!shown.contains("nota") && !shown.contains("mais") && !shown.contains("%"))
    }

    @Test func aBlockCommentInACalloutKeepsWhatFollowsItInTheCallout() {
        let note = "> [!info] Instruções\n> Preencha os campos.\n> %%\n> nota interna\n> %%\n> Depois salve."
        #expect(ReadingModel.blocks(for: note) == [.callout(Callout(
            kind: "info",
            title: [InlineRun(text: "Instruções")],
            blocks: [.paragraph([InlineRun(text: "Preencha os campos.")]), .paragraph([InlineRun(text: "Depois salve.")])],
            line: 0
        ))])
        #expect(ReadingModel.blocks(for: "> citação\n> %%\n> oculto\n> %%\n> mais citação") == [.quote([
            .paragraph([InlineRun(text: "citação")]), .paragraph([InlineRun(text: "mais citação")]),
        ])])
    }

    @Test func whatFollowsACommentStaysInTheListItemItOpenedIn() {
        let item = ListBlock.Item(isDone: nil, blocks: [.paragraph([InlineRun(text: "texto")])], line: 0)
        #expect(ReadingModel.blocks(for: "- %% nota\n  mais %% texto") == [.list(ListBlock(isOrdered: false, start: 1, items: [item]))])
    }

    @Test func aBlockCommentKeepsOnlyTheQuoteMarksItsOwnLineHas() {
        #expect(ReadingModel.blocks(for: "%%\n> citação velha\n%%\n> citação nova") == [.quote([.paragraph([InlineRun(text: "citação nova")])])])
        #expect(ReadingModel.blocks(for: "> %%\n> > mais fundo\n> %%\n> visível") == [.quote([.paragraph([InlineRun(text: "visível")])])])
        #expect(ReadingModel.blocks(for: "%%\noculto\n    %% resto") == [.paragraph([InlineRun(text: "resto")])])
    }

    @Test func keepsLineNumbersAcrossComments() {
        let note = "# A\n%%\nx\n\ny\n%%\n# B\n"
        #expect(ReadingModel.blocks(for: note).count == 2)
        #expect(ReadingModel.blockIndex(containingLine: 6, in: note) == 1)
    }

    @Test func anchorsAParagraphByTheIDThatEndsIt() {
        #expect(ReadingModel.blocks(for: "Texto final ^resumo") == [.anchored(id: "resumo", block: .paragraph([InlineRun(text: "Texto final")]))])
        #expect(ReadingModel.blocks(for: "linha um\nlinha dois ^Bloco-2  ") == [.anchored(id: "Bloco-2", block: .paragraph([
            InlineRun(text: "linha um"), InlineRun(text: "\n", kind: .lineBreak), InlineRun(text: "linha dois"),
        ]))])
    }

    @Test(arguments: ["**a** ^x", "[[Nota]] ^x", "`c` ^x", "#tag ^x", "https://x.com ^x", "![[a.png]] ^x"])
    func takesTheIDOffWhateverTheLineEndsWith(text: String) {
        guard case .anchored(let id, let block) = ReadingModel.blocks(for: text).first else {
            Issue.record("expected an anchored block")
            return
        }
        #expect(id == "x")
        #expect(!"\(block)".contains("^x"))
    }

    @Test(arguments: ["valor^x", "a ^x b", "a ^x_y", "a ^x.", "**a**^x", "*a ^x*", "`a ^x`", "ver [^1]"])
    func leavesTextThatIsntABlockIDAlone(text: String) {
        #expect(!"\(ReadingModel.blocks(for: text))".contains("anchored"))
    }

    @Test func givesListItemsTheirIDs() throws {
        guard case .list(let list) = ReadingModel.blocks(for: "- um ^a\n- dois\n  - três ^b").first else {
            Issue.record("expected a list")
            return
        }
        #expect(list.items.map(\.blockID) == ["a", nil])
        #expect(list.items[0].blocks == [.paragraph([InlineRun(text: "um")])])
        guard case .list(let nested) = list.items[1].blocks.last else {
            Issue.record("expected a nested list")
            return
        }
        #expect(nested.items.map(\.blockID) == ["b"])
    }

    @Test(arguments: ["- a\n- b", "> citação", "> [!tip] Dica\n> texto", "| a |\n| - |\n| 1 |"])
    func anchorsTheBlockBeforeALineThatHoldsOnlyAnID(block: String) {
        let blocks = ReadingModel.blocks(for: block + "\n\n^bloco\n\nDepois")
        #expect(blocks == [.anchored(id: "bloco", block: ReadingModel.blocks(for: block)[0]), .paragraph([InlineRun(text: "Depois")])])
    }

    @Test func anIDRightUnderABlockJoinsItsLastLine() throws {
        #expect(ReadingModel.blocks(for: "> citação\n^c") == [.quote([.anchored(id: "c", block: .paragraph([InlineRun(text: "citação")]))])])
        guard case .list(let list) = ReadingModel.blocks(for: "- a\n- b\n^l").first else {
            Issue.record("expected a list")
            return
        }
        #expect(list.items.map(\.blockID) == [nil, "l"])
        #expect(ReadingModel.blocks(for: "| a |\n| - |\n| 1 |\n^t") == [.anchored(id: "t", block: ReadingModel.blocks(for: "| a |\n| - |\n| 1 |")[0])])
    }

    @Test func anchorsACalloutByTheIDThatEndsItsOnlyLine() {
        let callout = Block.callout(Callout(kind: "note", title: [InlineRun(text: "Título")], blocks: [], line: 0))
        #expect(ReadingModel.blocks(for: "> [!note] Título ^cid") == [.anchored(id: "cid", block: callout)])
        let withBody = Block.callout(Callout(kind: "note", title: [InlineRun(text: "Título")], blocks: [.paragraph([InlineRun(text: "corpo")])], line: 0))
        #expect(ReadingModel.blocks(for: "> [!note] Título ^cid\n>\n> corpo") == [.anchored(id: "cid", block: withBody)])
    }

    @Test func keepsAnIDThatOpensTheNote() {
        #expect(ReadingModel.blocks(for: "^topo\n\nTexto") == [.anchored(id: "topo", block: .paragraph([])), .paragraph([InlineRun(text: "Texto")])])
    }

    @Test func countsBlocksTheSameWayWhenScrollingToALine() {
        let note = "# A\n\nTexto\n\n^id\n\n# B\n\n![[a.png]] ^img"
        let blocks = ReadingModel.blocks(for: note)
        #expect(blocks.count == 4)
        #expect(ReadingModel.blockIndex(containingLine: 6, in: note) == 2)
        #expect(ReadingModel.embeds(in: blocks).map(\.displayText) == ["a.png"])
    }

    @Test func linksABareURLInACompactTableCell() {
        let note = "| PR | estado |\n|---|---|\n|https://github.com/o/r/pull/1|ok|"
        guard case .table(let table) = ReadingModel.blocks(for: note).first else {
            Issue.record("expected a table")
            return
        }
        #expect(table.rows == [[
            [InlineRun(text: "https://github.com/o/r/pull/1", kind: .link(destination: "https://github.com/o/r/pull/1"))],
            [InlineRun(text: "ok")],
        ]])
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

    @Test func colorsBareURLsAsLinks() {
        let text = "PR (https://x.com/pull/1). [PR](https://y.com) `https://z.com`"
        // Markdown's own links come first, then what `InlineScanner` finds.
        #expect(spans(text, .link) == ["[PR](https://y.com)", "https://x.com/pull/1"])
    }

    @Test func dimsCommentsAndTheMarkdownInThem() {
        let text = "a %%**b** [[L]] #t https://x.com%% c\n\n%%\n# h\n%%"
        #expect(spans(text, .comment) == ["%%**b** [[L]] #t https://x.com%%", "%%\n# h\n%%"])
        #expect(spans(text, .marker) == ["%%", "%%", "%%", "%%"])
        #expect(spans(text, .strong).isEmpty && spans(text, .link).isEmpty && spans(text, .tag).isEmpty)
        #expect(spans(text, .heading(level: 1)).isEmpty)
    }

    @Test func dimsBlockIDsWhereReadingViewHidesThem() {
        let text = "Texto ^resumo\n\n- item ^a\n\n| a |\n| - |\n| 1 |\n^tabela\n\n```\ncódigo ^nao\n```\n\n# Título ^nao\n\nvalor^nao"
        #expect(spans(text, .marker).filter { $0.hasPrefix("^") } == ["^resumo", "^a", "^tabela"])
    }

    @Test func skipsObsidianSyntaxInsideCode() {
        let text = "```\n#nao-e-tag [[nao-e-link]]\n```\n`#inline` #sim"
        #expect(spans(text, .tag) == ["#sim"])
        #expect(spans(text, .link).isEmpty)
    }
}

@Suite struct BareURLTests {
    func urls(in text: String) -> [String] {
        InlineScanner.matches(in: text).compactMap { match in
            if case .url(let url) = match.kind { url.text } else { nil }
        }
    }

    @Test(arguments: [
        ("PR #63 (https://bitbucket.org/o/r/pull-requests/63));", "https://bitbucket.org/o/r/pull-requests/63"),
        ("PR (https://github.com/o/r/pull/1):", "https://github.com/o/r/pull/1"),
        ("Design: https://claude.ai/artifact/JPTe.", "https://claude.ai/artifact/JPTe"),
        ("Veja https://x.com/a?, que tal?", "https://x.com/a"),
        ("Pronto: https://y.com/b!", "https://y.com/b"),
        ("https://en.wikipedia.org/wiki/Pikachu_(Electric)", "https://en.wikipedia.org/wiki/Pikachu_(Electric)"),
        ("(https://en.wikipedia.org/wiki/Pikachu_(Electric))", "https://en.wikipedia.org/wiki/Pikachu_(Electric)"),
        ("https://x.com/search?q=a&amp;", "https://x.com/search?q=a"),
        ("https://x.com/a;", "https://x.com/a"),
        ("**https://x.com/forte**", "https://x.com/forte"),
        ("_www.commonmark.org/help_", "www.commonmark.org/help"),
        ("~www.x.com~", "www.x.com"),
        ("HTTPS://X.COM/A", "HTTPS://X.COM/A"),
        ("dev em http://localhost:3000/login.", "http://localhost:3000/login"),
        ("ftp://files.x.com/a.zip", "ftp://files.x.com/a.zip"),
        ("até https://x.com<br>", "https://x.com"),
        ("https://pt.wikipedia.org/wiki/São_Paulo", "https://pt.wikipedia.org/wiki/São_Paulo"),
    ])
    func endsWhereGFMEndsIt(text: String, url: String) {
        #expect(urls(in: text) == [url])
    }

    // The editor scans the raw note, where emphasis marks are still there. Reading view gets the text without them
    // and finds the same address.
    @Test(arguments: [
        ("_https://under.com_", "https://under.com"),
        ("__https://bold-under.com__", "https://bold-under.com"),
        ("_www.x.com_", "www.x.com"),
        ("https://fonts.googleapis.com/css?family=Roboto|Open+Sans", "https://fonts.googleapis.com/css?family=Roboto|Open+Sans"),
        ("https://x.com/a%%b", "https://x.com/a%%b"),
    ])
    func endsBeforeEmphasisAroundTheAddress(text: String, url: String) {
        #expect(urls(in: text) == [url])
    }

    @Test(arguments: [
        "https://", "só https:// aqui", "xhttps://x.com", "2https://x.com", "https://-x", "www.", "awww.x.com", "Www.x.com",
        "www.x_y.com", "https://a.b_c.d", "mailto:a@b.com", "#tag/https://x.com", "[[https://x.com]]", "a@www.x.com",
    ])
    func needsAWordBoundaryAndAValidDomain(text: String) {
        #expect(urls(in: text).isEmpty)
    }

    @Test func linksBareURLsOnlyOutsideTheirOwnTarget() {
        #expect(BareURL("www.x.com").destination == "http://www.x.com")
        #expect(BareURL("https://x.com").destination == "https://x.com")
        #expect(urls(in: "a https://x.com b www.y.org") == ["https://x.com", "www.y.org"])
    }
}
