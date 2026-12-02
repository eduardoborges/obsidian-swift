import Foundation
import Testing
@testable import VaultKit

@Suite struct LivePreviewTests {
    /// The text left visible with the caret at `caret`.
    func visible(_ text: String, caret: Int) -> String {
        let preview = LivePreview.analyze(text)
        let hidden = preview.hiddenRanges(for: NSRange(location: caret, length: 0))
        let nsText = text as NSString
        return (0..<nsText.length)
            .filter { index in !hidden.contains { $0.contains(index) } }
            .map { nsText.substring(with: NSRange(location: $0, length: 1)) }
            .joined()
    }

    /// The text left visible with no caret in the note, as the editor shows it without the keyboard.
    func visibleAway(_ text: String) -> String {
        let hidden = LivePreview.analyze(text).hidden.map(\.range)
        let nsText = text as NSString
        return (0..<nsText.length)
            .filter { index in !hidden.contains { $0.contains(index) } }
            .map { nsText.substring(with: NSRange(location: $0, length: 1)) }
            .joined()
    }

    /// As in Obsidian: a heading's marks show with the caret anywhere on its line, a bullet with the caret on its
    /// `-`, and a task with the caret anywhere from its `-` through its `]`.
    @Test func showsHeadingAndListMarkersAroundTheCaret() {
        let text = "# Title\n- item\n- [x] done\n"
        let nsText = text as NSString
        let item = nsText.range(of: "- item").location
        let task = nsText.range(of: "- [x]").location
        #expect(visible(text, caret: nsText.length) == "Title\nitem\ndone\n")
        #expect(visible(text, caret: 0) == "# Title\nitem\ndone\n")
        #expect(visible(text, caret: 7) == "# Title\nitem\ndone\n")
        #expect(visible(text, caret: item) == "Title\n- item\ndone\n")
        #expect(visible(text, caret: item + 1) == "Title\n- item\ndone\n")
        #expect(visible(text, caret: item + 2) == "Title\nitem\ndone\n")
        #expect(visible(text, caret: task) == "Title\nitem\n- [x] done\n")
        #expect(visible(text, caret: task + 5) == "Title\nitem\n- [x] done\n")
        #expect(visible(text, caret: task + 6) == "Title\nitem\ndone\n")
    }

    /// A heading's marks show on a line that holds nothing else, as in Obsidian, so an empty heading isn't a blank line.
    @Test func showsTheMarksOfAnEmptyHeading() {
        #expect(visibleAway("# \ntexto") == "# \ntexto")
        #expect(visibleAway("##\ntexto") == "##\ntexto")
    }

    /// The caret on a quote's line shows that line's `>`, with any nested ones, and leaves the other lines' hidden.
    @Test func showsAQuotesMarksOnTheCaretsLine() {
        let text = "> um\n> > dois\n> três"
        let nsText = text as NSString
        #expect(visibleAway(text) == "um\ndois\ntrês")
        #expect(visible(text, caret: 0) == "> um\ndois\ntrês")
        #expect(visible(text, caret: nsText.range(of: "dois").location) == "um\n> > dois\ntrês")
        #expect(visible(text, caret: nsText.length) == "um\ndois\n> três")
        // A callout's never show, since the editor draws it in place.
        #expect(visible("> [!tip] Dica\n> corpo", caret: 0) == "Dica\ncorpo")
    }

    /// The editors leave Backspace alone on a table's lines, where a marker at the start of a line is part of a row.
    @Test func tellsWhereTablesAre() {
        let text = "texto\n\n> | a | b |\n> | - | - |\n> | 1 | 2 |\n\n- item"
        let nsText = text as NSString
        let preview = LivePreview.analyze(text)
        let tracker = LivePreviewTracker(nsText)
        for (needle, isTable) in [("| a", true), ("| 1", true), ("texto", false), ("item", false)] {
            let location = nsText.range(of: needle).location
            #expect(preview.isInsideTable(location) == isTable, "\(needle)")
            #expect(tracker.isInsideTable(location) == isTable, "\(needle)")
        }
    }

    /// The indentation of a nested item stays hidden, with the paragraph indent in its place.
    @Test func keepsANestedItemsIndentationHidden() {
        let text = "- a\n\t- b"
        #expect(visible(text, caret: 5) == "a\n- b")
    }

    @Test func revealsInlineSyntaxOnlyAroundTheCaret() {
        let text = "a **bold** and *it*"
        #expect(visible(text, caret: 0) == "a bold and it")
        #expect(visible(text, caret: 5) == "a **bold** and it")
        // Right after the closing `**` counts as outside: what was just typed is already formatted.
        #expect(visible(text, caret: 10) == "a bold and it")
    }

    @Test func showsWikiLinkAliasesOnly() {
        let text = "ver [[Saúde/Treino|treino]] e [[Ideias]]"
        #expect(visible(text, caret: 0) == "ver treino e Ideias")
        let preview = LivePreview.analyze(text)
        let nsText = text as NSString
        #expect(preview.links.map { nsText.substring(with: $0.range) } == ["treino", "Ideias"])
    }

    /// What the editor shows with the caret at `caret`, with the separator drawn where a link's `#` holds it.
    func shown(_ text: String, caret: Int) -> String {
        let hidden = LivePreview.analyze(text).hiddenSyntax(for: NSRange(location: caret, length: 0))
        // Goes by UTF-16 units, so an emoji's two halves come back together.
        let units = Array(text.utf16).enumerated().flatMap { index, unit in
            guard let syntax = hidden.first(where: { $0.range.contains(index) }) else { return [unit] }
            return syntax.holdsSubpathSeparator ? Array(LinkSubpath.separator.utf16) : []
        }
        return String(decoding: units, as: UTF16.self)
    }

    /// A link to a heading or block shows as it does in reading view, and as written with the caret inside it.
    @Test(arguments: [
        "[[Treino#Semana atual]]", "[[Treino#Semana atual#Sub]]", "[[#Seção A#Seção B]]", "[[Navegação#^resumo]]",
        "[[Navegação#]]", "[[#^fim]]", "[[Treino##Sub]]", "[[ Treino # Sub ]]", "[[Navegação#Plano#Semana 2]]",
        "[[#Ação 😀]]", "[[Nota #️⃣]]",
    ])
    func showsSubpathLinksAsReadingViewDoes(link: String) throws {
        let text = "ver \(link) fim"
        let match = try #require(InlineScanner.matches(in: text).first)
        guard case .wikiLink(let wikiLink) = match.kind else { Issue.record("no link in \(text)"); return }
        #expect(shown(text, caret: 0) == "ver \(wikiLink.displayText) fim")
        #expect(shown(text, caret: 6) == text)
        // The whole text between the brackets stays the link, so a click on the separator follows it.
        let nsText = text as NSString
        #expect(LivePreview.analyze(text).links.map { nsText.substring(with: $0.range) } == [String(link.dropFirst(2).dropLast(2))])
    }

    @Test func leavesAliasesAndEmptyLinksAsTheyAre() {
        let text = "[[Navegação#^resumo|apelido]] | [[Navegação#Plano\\|Plano tabela]] | [[#]] | [[Nota]]"
        #expect(shown(text, caret: text.utf16.count) == "apelido | Plano tabela | # | Nota")
    }

    /// A table in a list stays text, where an escaped pipe still ends a link's target.
    @Test func showsTheAliasAfterAnEscapedPipe() {
        let text = "- Treinos\n\n  | Nota | Link |\n  | --- | --- |\n  | a | [[Saúde/Treino\\|treino]] |\n"
        let preview = LivePreview.analyze(text)
        let nsText = text as NSString
        #expect(preview.links.map { nsText.substring(with: $0.range) } == ["treino"])
        #expect(preview.links.first?.target == .wiki(WikiLink(target: "Saúde/Treino", alias: "treino")))
    }

    /// The editor draws the file in place of an embed, so none of its text shows, size and alias included.
    @Test func hidesEmbedsWhole() {
        let text = "![[grafico.png|300]] | ![[Nota|300]] | ![[tela.png\\|24]] | ![alt|20](a.png)"
        #expect(visible(text, caret: text.utf16.count) == " |  |  | ")
        #expect(LivePreview.analyze(text).links.isEmpty)
    }

    @Test func hidesMarkdownLinkTargets() {
        let text = "[Projetos](Projetos/Roteiro%20do%20app.md) fim"
        #expect(visible(text, caret: 0) == "Projetos fim")
        #expect(LivePreview.analyze(text).links.first?.target == .markdown("Projetos/Roteiro%20do%20app.md"))
    }

    @Test func linksBareURLsWithoutHidingAnything() {
        let text = "veja https://obsidian.md agora, ou www.obsidian.md."
        #expect(visible(text, caret: 0) == text)
        let preview = LivePreview.analyze(text)
        let nsText = text as NSString
        #expect(preview.links.map { nsText.substring(with: $0.range) } == ["https://obsidian.md", "www.obsidian.md"])
        #expect(preview.links.map(\.target) == [.markdown("https://obsidian.md"), .markdown("http://www.obsidian.md")])
    }

    @Test func endsABareURLWhereTheTextReadingViewSeesEnds() {
        let text = "_https://under.com_ e https://x.com/a%%c%% https://y.com/b`código` https://z.com/c[d](e) https://w.com/a|b"
        let nsText = text as NSString
        // Markdown's own links come first, then what `InlineScanner` finds.
        #expect(LivePreview.analyze(text).links.map { nsText.substring(with: $0.range) } == [
            "d", "https://under.com", "https://x.com/a", "https://y.com/b", "https://z.com/c", "https://w.com/a|b",
        ])
        guard case .paragraph(let runs) = ReadingModel.blocks(for: text).first else {
            Issue.record("expected a paragraph")
            return
        }
        #expect(runs.compactMap { if case .link = $0.kind { $0.text } else { nil } } == [
            "https://under.com", "https://x.com/a", "https://y.com/b", "https://z.com/c", "d", "https://w.com/a|b",
        ])
        #expect(SyntaxHighlighter.spans(in: text).filter { $0.role == .link }.map { nsText.substring(with: $0.range) } == [
            "[d](e)", "https://under.com", "https://x.com/a", "https://y.com/b", "https://z.com/c", "https://w.com/a|b",
        ])
    }

    @Test func endsABareURLAtATableCellsPipe() {
        let text = "> | PR | estado |\n> |---|---|\n> |https://github.com/o/r/pull/1|ok|"
        let link = LivePreview.analyze(text).links.first
        #expect(link.map { (text as NSString).substring(with: $0.range) } == "https://github.com/o/r/pull/1")
        #expect(link?.target == .markdown("https://github.com/o/r/pull/1"))
    }

    @Test func linksAnAutolinksAddressAndKeepsItsBrackets() {
        let text = "veja <https://obsidian.md> agora"
        #expect(visible(text, caret: 0) == text)
        let link = LivePreview.analyze(text).links.first
        #expect(link.map { (text as NSString).substring(with: $0.range) } == "https://obsidian.md")
        #expect(link?.target == .markdown("https://obsidian.md"))
    }

    @Test func leavesURLsInCodeAndInsideOtherLinksAlone() {
        let text = "`https://a.com` [b](https://b.com) ![c](https://c.com/i.png) [[https://d.com]] <span title=\"https://e.com\"> https://f.com\n```\nhttps://g.com\n```"
        let preview = LivePreview.analyze(text)
        let nsText = text as NSString
        #expect(preview.links.map { nsText.substring(with: $0.range) } == ["b", "https://d.com", "https://f.com"])
        #expect(preview.links.last?.target == .markdown("https://f.com"))
    }

    @Test func dimsBlockIDsAndHidesNothing() {
        let text = "Texto ^resumo\n\n**a** ^b\n\n> citação\n\n^c"
        let preview = LivePreview.analyze(text)
        let markers = preview.styles.filter { $0.role == .marker }.map { (text as NSString).substring(with: $0.range) }
        #expect(markers.filter { $0.hasPrefix("^") } == ["^resumo", "^b", "^c"])
        #expect(visible(text, caret: 0).contains("^resumo"))
    }

    @Test(arguments: ["a ^x_y", "valor^x", "**a**^x", "```\na ^x\n```", "`a ^x`"])
    func leavesTextThatIsntABlockIDUndimmed(text: String) {
        let preview = LivePreview.analyze(text)
        #expect(!preview.styles.contains { $0.role == .marker && (text as NSString).substring(with: $0.range).hasPrefix("^") })
    }

    @Test func showsCommentsWhole() {
        let text = "a %%**b** [[L]] #t https://x.com [c](d)%% e\n\n%%\n# h\n\n- [ ] t\n> q\n%%\nf"
        #expect(visible(text, caret: 0) == text)
        let preview = LivePreview.analyze(text)
        #expect(preview.links.isEmpty)
        #expect(preview.blocks.isEmpty)
        let comments = preview.styles.filter { $0.role == .comment }.map { (text as NSString).substring(with: $0.range) }
        #expect(comments == ["%%**b** [[L]] #t https://x.com [c](d)%%", "%%\n# h\n\n- [ ] t\n> q\n%%"])
    }

    @Test func hidesTheQuoteMarksOfTheLinesACommentCovers() {
        #expect(visible("> [!note] Bloco\n> %%\n> comentário\n> %%\n> fim", caret: 0) == "Bloco\n%%\ncomentário\n%%\nfim")
        // As many `>` as the comment's first line has before `%%`. The others are the comment's text.
        #expect(visibleAway("> %%\n> > mais fundo\n> %%\n> visível") == "%%\n> mais fundo\n%%\nvisível")
        #expect(visibleAway("> a\n%%\n> b\n%%") == "a\n%%\n> b\n%%")
        #expect(visibleAway("- %%\n  > q\n  %%\n  > r").hasPrefix("%%\n  > q\n"))
    }

    @Test func leavesACommentInALinkLabelOutOfTheLink() {
        let text = "[a %%b%% c](https://x.com)"
        let links = LivePreview.analyze(text).links
        #expect(links.map { (text as NSString).substring(with: $0.range) } == ["a ", " c"])
        #expect(links.allSatisfy { $0.target == .markdown("https://x.com") })
    }

    @Test func anUnclosedCommentRunsToTheEnd() {
        let text = "a\n\n%% rascunho\n\n# h\n- item"
        let preview = LivePreview.analyze(text)
        #expect(preview.blocks.isEmpty)
        #expect(preview.styles.filter { $0.role == .comment }.map(\.range) == [NSRange(location: 3, length: (text as NSString).length - 3)])
        #expect(preview.styles.filter { $0.role == .marker }.map(\.range) == [NSRange(location: 3, length: 2)])
    }

    @Test func leavesPercentSignsInCodeAlone() {
        let text = "`%%a%%` x\n```\n%%\n```\ny [[L]]"
        let preview = LivePreview.analyze(text)
        #expect(!preview.styles.contains { $0.role == .comment })
        #expect(preview.links.count == 1)
    }

    @Test func collapsesCodeFencesUntilTheCaretIsInside() {
        let text = "antes\n```swift\nlet x = 1\n```\ndepois"
        #expect(visible(text, caret: 0) == "antes\nlet x = 1\ndepois")
        #expect(visible(text, caret: 16) == text)
        let block = LivePreview.analyze(text).blocks.first { if case .codeBlock = $0.kind { true } else { false } }
        #expect(block?.kind == .codeBlock(language: "swift"))
    }

    @Test func doesNotTouchSyntaxInsideCode() {
        let text = "```\n# not a heading [[nope]] **no**\n```"
        #expect(visible(text, caret: 5) == text)
    }

    @Test func hidesFrontmatterUntilTheCaretEntersIt() {
        let text = "---\ntags: [a]\n---\n# Title"
        #expect(visible(text, caret: 19) == "# Title")
        #expect(visible(text, caret: 5) == "---\ntags: [a]\n---\nTitle")
    }

    @Test func recognizesCallouts() throws {
        let text = "> [!tip] Dica\n> Use **Cmd+O**."
        let preview = LivePreview.analyze(text)
        let block = try #require(preview.blocks.first)
        #expect(block.kind == .callout(kind: "tip"))
        #expect(visible(text, caret: 0) == "Dica\nUse Cmd+O.")
    }

    @Test func describesListBlocks() {
        let text = "- a\n\t- b\n- [ ] c\n1. d\n"
        let kinds = LivePreview.analyze(text).blocks.map { "\($0.kind) \($0.depth)" }
        #expect(kinds == ["bullet 0", "bullet 1", "task(isDone: false) 0", "ordered 0"])
        #expect(visible(text, caret: (text as NSString).length) == "a\nb\nc\n1. d\n")
    }

    @Test func foldsOnlyFencesAndFrontmatter() {
        let text = "---\na: 1\n---\n```\ncode\n```\n- "
        let folding = LivePreview.analyze(text).hidden.filter(\.foldsLines).map { (text as NSString).substring(with: $0.range) }
        #expect(folding == ["---\na: 1\n---\n", "```\n", "```\n"])
    }

    @Test func leavesAloneTheLinesATableSplitsFromItsHeader() {
        // cmark-gfm places the bold on the second line near the top of the note instead. The table itself hides
        // behind its grid.
        let text = "# Title\n\nIntro **bold**\nsecond **b** [x](y)\n| a | *b* |\n| --- | --- |\n| 1 | **2** |\n"
        #expect(visible(text, caret: 0) == "# Title\n\nIntro **bold**\nsecond **b** [x](y)\n")
        #expect(LivePreview.analyze(text).styles.filter { $0.role == .strong }.map(\.range) == [(text as NSString).range(of: "**2**")])
    }

    @Test func hidesTheIndentOfAListNestedInAQuote() {
        let text = "> - um\n>   - dois\n>   1. três\n> > - a\n> >   - b\n"
        #expect(visibleAway(text) == "um\ndois\n1. três\na\nb\n")
        let depths = LivePreview.analyze(text).blocks.filter { $0.kind == .bullet || $0.kind == .ordered }.map(\.depth)
        #expect(depths == [0, 1, 1, 0, 1])
    }

    @Test func keepsOrderedNumbersVisible() {
        #expect(visible("1. um\n2. dois", caret: 0) == "1. um\n2. dois")
    }

    /// As after a click: with every line marker hidden, a caret that lands in one goes on to the text.
    private let allHidden: (LivePreview.HiddenSyntax) -> Bool = { _ in true }

    @Test func snapsTheCaretOutOfHiddenMarkers() {
        let preview = LivePreview.analyze("texto\n- [ ] item")
        // `- [ ] ` spans 6..<12. Inside it, going forward lands after it; going back, at the end of the line above.
        #expect(preview.snappedCaret(8, movingBackward: false, leaving: allHidden) == 12)
        #expect(preview.snappedCaret(11, movingBackward: true, leaving: allHidden) == 5)
        #expect(preview.snappedCaret(12, movingBackward: true, leaving: allHidden) == 12)
        // A step goes into the marker, which shows around the caret.
        #expect(preview.snappedCaret(11, movingBackward: true) == 11)
    }

    @Test func snapsPastANestedItemsIndentation() {
        let preview = LivePreview.analyze("- a\n\t- b")
        // The tab at 4 never shows. Forward, the caret stops at the `-`, which shows.
        #expect(preview.snappedCaret(4, movingBackward: false) == 5)
        #expect(preview.snappedCaret(4, movingBackward: false, leaving: allHidden) == 7)
        #expect(preview.snappedCaret(5, movingBackward: true) == 5)
    }

    @Test func snapsThroughNestedMarkers() {
        let preview = LivePreview.analyze("> - item")
        #expect(preview.snappedCaret(0, movingBackward: false, leaving: allHidden) == 4)
        #expect(preview.snappedCaret(0, movingBackward: false) == 0)
    }

    @Test func snapsForwardFromNestedMarkersOnTheFirstLine() {
        #expect(LivePreview.analyze("> - a\n").snappedCaret(3, movingBackward: true, leaving: allHidden) == 4)
        #expect(LivePreview.analyze("> - a\n").snappedCaret(1, movingBackward: true, leaving: allHidden) == 4)
        #expect(LivePreview.analyze(">   - b\n").snappedCaret(5, movingBackward: true, leaving: allHidden) == 6)
        #expect(LivePreview.analyze("x\n> - a\n>   - b\n").snappedCaret(13, movingBackward: true, leaving: allHidden) == 7)

        for text in ["> - a\n", ">   - b\n", "> - [ ] a\n", "> > - a\n>   - b\n", "> > > > - a\n", "> > > - [ ] a\n", "x\n> - a\n>   - b\n"] {
            let preview = LivePreview.analyze(text)
            let tracker = LivePreviewTracker(NSMutableString(string: text))
            let markers = preview.hidden.filter { $0.revealRange == nil }.map(\.range)
            let lineMarkers = markers + preview.hidden.filter(\.isLineMarker).map(\.range)
            for location in 0...(text as NSString).length {
                for backward in [false, true] {
                    let caret = preview.snappedCaret(location, movingBackward: backward)
                    #expect(!markers.contains { $0.contains(caret) }, "\(text.debugDescription) \(location) backward \(backward) -> \(caret)")
                    #expect(tracker.snappedCaret(location, movingBackward: backward) == caret, "\(text.debugDescription) \(location)")
                    let clicked = preview.snappedCaret(location, movingBackward: backward, leaving: allHidden)
                    #expect(!lineMarkers.contains { $0.contains(clicked) }, "\(text.debugDescription) \(location) backward \(backward) -> \(clicked)")
                    #expect(tracker.snappedCaret(location, movingBackward: backward, leaving: allHidden) == clicked, "\(text.debugDescription) \(location)")
                }
            }
        }
    }

    @Test(arguments: ["Bem-vindo.md", "Ideias soltas.md", "Projetos/Roteiro do app.md", "Áreas/Saúde/Treino.md", "Diário/2026-11-29.md", "Rascunho vazio.md", "Imagens e anexos.md"])
    func hiddenRangesStayInsideEveryFixtureNote(path: String) throws {
        let text = try NoteStore.load(sampleVault.appending(path: path)).text
        let length = (text as NSString).length
        let preview = LivePreview.analyze(text)
        for caret in 0...length {
            for range in preview.hiddenRanges(for: NSRange(location: caret, length: 0)) {
                #expect(range.location >= 0 && NSMaxRange(range) <= length)
            }
        }
    }
}

@Suite struct EditingRulesTests {
    func apply(_ edit: TextEdit?, to text: String) -> String? {
        guard let edit else { return nil }
        return (text as NSString).replacingCharacters(in: edit.range, with: edit.replacement)
    }

    @Test func continuesBulletsTasksAndNumbers() {
        #expect(apply(EditingRules.newline(in: "- um", at: 4), to: "- um") == "- um\n- ")
        #expect(apply(EditingRules.newline(in: "- [x] feito", at: 11), to: "- [x] feito") == "- [x] feito\n- [ ] ")
        #expect(apply(EditingRules.newline(in: "9. nove", at: 7), to: "9. nove") == "9. nove\n10. ")
        #expect(apply(EditingRules.newline(in: "\t* sub", at: 6), to: "\t* sub") == "\t* sub\n\t* ")
        #expect(apply(EditingRules.newline(in: "> citação", at: 9), to: "> citação") == "> citação\n> ")
    }

    @Test func splitsAnItemInTheMiddle() {
        let text = "- antes depois"
        let edit = EditingRules.newline(in: text, at: 8)
        #expect(apply(edit, to: text) == "- antes \n- depois")
        #expect(edit?.caret == 11)
    }

    @Test func endsTheListOnAnEmptyItem() {
        #expect(apply(EditingRules.newline(in: "- um\n- ", at: 7), to: "- um\n- ") == "- um\n")
        #expect(apply(EditingRules.newline(in: "> - ", at: 4), to: "> - ") == "> ")
        #expect(apply(EditingRules.newline(in: "> ", at: 2), to: "> ") == "")
    }

    @Test func leavesPlainLinesAndCodeToTheTextView() {
        #expect(EditingRules.newline(in: "texto", at: 5) == nil)
        #expect(EditingRules.newline(in: "```\n- not a list\n```", at: 16) == nil)
        #expect(EditingRules.newline(in: "~~~\n```\n- still code\n~~~", at: 22) == nil)
        #expect(EditingRules.newline(in: "---\n- a: 1\n---\n", at: 10) == nil)
        // After a closed fence, lists work again.
        #expect(EditingRules.newline(in: "```\nx\n```\n- item", at: 16) != nil)
    }

    @Test func backspaceAfterAMarkerTurnsTheBlockIntoText() {
        #expect(apply(EditingRules.deleteBackward(in: "# Título", at: 2), to: "# Título") == "Título")
        #expect(apply(EditingRules.deleteBackward(in: "- [ ] tarefa", at: 6), to: "- [ ] tarefa") == "tarefa")
        #expect(apply(EditingRules.deleteBackward(in: "> - item", at: 4), to: "> - item") == "> item")
        #expect(EditingRules.deleteBackward(in: "# Título", at: 5) == nil)
        // A callout goes back to a plain quote first, then to text.
        #expect(apply(EditingRules.deleteBackward(in: "> [!tip] Dica", at: 9), to: "> [!tip] Dica") == "> Dica")
        #expect(apply(EditingRules.deleteBackward(in: "> Dica", at: 2), to: "> Dica") == "Dica")
        #expect(apply(EditingRules.deleteBackward(in: "> > Dica", at: 4), to: "> > Dica") == "> Dica")
        #expect(apply(EditingRules.deleteBackward(in: "1. um", at: 3), to: "1. um") == "um")
        #expect(apply(EditingRules.deleteBackward(in: "- item", at: 2), to: "- item") == "item")
        // An empty block becomes an empty line.
        #expect(apply(EditingRules.deleteBackward(in: "## ", at: 3), to: "## ") == "")
        #expect(apply(EditingRules.deleteBackward(in: "- [ ] ", at: 6), to: "- [ ] ") == "")
        #expect(EditingRules.deleteBackward(in: "```\n- code\n```", at: 6) == nil)
        #expect(EditingRules.deleteBackward(in: "---\n- a\n---\n", at: 6) == nil)
        #expect(EditingRules.deleteBackward(in: "texto", at: 3) == nil)
        #expect(EditingRules.deleteBackward(in: "- item", at: 0) == nil)
    }

    /// A nested item keeps its indentation, so it stays under the item above. The next Backspace deletes the
    /// indentation one character at a time.
    @Test func backspaceKeepsANestedItemsIndentation() {
        #expect(apply(EditingRules.deleteBackward(in: "- a\n\t- b", at: 7), to: "- a\n\t- b") == "- a\n\tb")
        #expect(apply(EditingRules.deleteBackward(in: "1. a\n    2. b", at: 12), to: "1. a\n    2. b") == "1. a\n    b")
        #expect(EditingRules.deleteBackward(in: "- a\n\tb", at: 5) == nil)
    }

    /// Only a caret past the whole marker turns the block into text. Inside the marker, Backspace deletes one
    /// character, as it does anywhere else.
    @Test func backspaceInsideAMarkerDeletesOneCharacter() {
        #expect(EditingRules.deleteBackward(in: "- [ ] x", at: 2) == nil)
        #expect(EditingRules.deleteBackward(in: "- [ ] x", at: 5) == nil)
        #expect(EditingRules.deleteBackward(in: "## Título", at: 2) == nil)
        #expect(EditingRules.deleteBackward(in: "> - item", at: 2) == nil)
        #expect(EditingRules.deleteBackward(in: "-  item", at: 2) == nil)
        #expect(EditingRules.deleteBackward(in: "- [ ]", at: 5) == nil)
        #expect(EditingRules.deleteBackward(in: "#Título", at: 1) == nil)
    }

    @Test func togglesTasks() {
        #expect(apply(EditingRules.toggleTask(in: "- [ ] a\n- [x] b", at: 3), to: "- [ ] a\n- [x] b") == "- [x] a\n- [x] b")
        #expect(apply(EditingRules.toggleTask(in: "- [ ] a\n- [x] b", at: 10), to: "- [ ] a\n- [x] b") == "- [ ] a\n- [ ] b")
        #expect(EditingRules.toggleTask(in: "- a", at: 1) == nil)
    }

    @Test func indentsListItems() {
        #expect(apply(EditingRules.indent(in: "- a\n- b", at: 7, outdent: false), to: "- a\n- b") == "- a\n\t- b")
        #expect(apply(EditingRules.indent(in: "- a\n\t- b\n\t- c", at: 12, outdent: false), to: "- a\n\t- b\n\t- c") == "- a\n\t- b\n\t\t- c")
        #expect(apply(EditingRules.indent(in: "\t- a", at: 4, outdent: true), to: "\t- a") == "- a")
        #expect(apply(EditingRules.indent(in: "    - a", at: 7, outdent: true), to: "    - a") == "- a")
        #expect(EditingRules.indent(in: "texto", at: 2, outdent: false) == nil)
    }

    @Test func doesNotIndentAnItemWithNothingToNestUnder() {
        #expect(EditingRules.indent(in: "- a", at: 3, outdent: false) == nil)
        #expect(EditingRules.indent(in: "## Fase\n- a", at: 11, outdent: false) == nil)
        // One level at a time: `c` can't go deeper than one past `b`.
        #expect(EditingRules.indent(in: "- b\n\t- c", at: 8, outdent: false) == nil)
    }

    @Test func threeDashesAtTheStartOfANoteStartProperties() {
        #expect(EditingRules.startsProperties(in: "--", at: 2, typing: "-") == TextEdit(range: NSRange(location: 0, length: 2), replacement: "", caret: 0))
        #expect(EditingRules.startsProperties(in: "--\n", at: 2, typing: "-")?.range == NSRange(location: 0, length: 3))
        // At the start of a note with text, only the dashes go, and the text stays below the new frontmatter.
        #expect(EditingRules.startsProperties(in: "--\nTexto", at: 2, typing: "-") == TextEdit(range: NSRange(location: 0, length: 2), replacement: "", caret: 0))
        // Anywhere else, `---` is a rule or a fence.
        #expect(EditingRules.startsProperties(in: "--Texto", at: 2, typing: "-") == nil)
        #expect(EditingRules.startsProperties(in: "Texto\n--", at: 8, typing: "-") == nil)
        #expect(EditingRules.startsProperties(in: "-", at: 1, typing: "-") == nil)
        #expect(EditingRules.startsProperties(in: "--", at: 2, typing: " ") == nil)
    }

    /// Backspace at the start of the body would delete the closing fence's line break: the fence joins the
    /// first line and the properties become text.
    @Test func editsFromTheBodyDoNotCutIntoFoldedFrontmatter() {
        let note = "---\nstatus: done\n---\nBody"
        let blockEnd = 21
        #expect(Frontmatter.find(in: (note as NSString).replacingCharacters(in: NSRange(location: 20, length: 1), with: "")) == nil)
        #expect(cutsIntoFrontmatter(20, 1, blockEnd: blockEnd))
        #expect(cutsIntoFrontmatter(17, 4, blockEnd: blockEnd))
        #expect(cutsIntoFrontmatter(0, 0, blockEnd: blockEnd))
        // Select All doesn't let an edit cut into the block either.
        #expect(cutsIntoFrontmatter(20, 1, blockEnd: blockEnd, afterSelectAll: true))
        // Typing in the body is fine.
        #expect(!cutsIntoFrontmatter(21, 0, blockEnd: blockEnd))
        #expect(!cutsIntoFrontmatter(21, 4, blockEnd: blockEnd))
    }

    /// A selection from the top of the note into the body stays when the block folds, as when Properties in
    /// document goes from source to visible, or when a composition holds off the selection rules. Typing replaces
    /// the block only after Select All, along with the whole note.
    @Test func onlySelectAllReplacesFoldedFrontmatter() {
        let blockEnd = 21
        #expect(!cutsIntoFrontmatter(0, 21, blockEnd: blockEnd, afterSelectAll: true))
        #expect(!cutsIntoFrontmatter(0, 25, blockEnd: blockEnd, afterSelectAll: true))
        #expect(cutsIntoFrontmatter(0, 21, blockEnd: blockEnd))
        #expect(cutsIntoFrontmatter(0, 23, blockEnd: blockEnd))
        #expect(cutsIntoFrontmatter(0, 25, blockEnd: blockEnd))
    }

    private func cutsIntoFrontmatter(_ location: Int, _ length: Int, blockEnd: Int, afterSelectAll: Bool = false) -> Bool {
        EditingRules.cutsIntoFrontmatter(NSRange(location: location, length: length), blockEnd: blockEnd, afterSelectAll: afterSelectAll)
    }

    /// Shift-Up on the body's first line selects from the top of the note.
    @Test func selectionsFromTheBodyStopAtTheBodyStart() {
        let note = "---\nstatus: done\n---\n# Title\nBody"
        let blockEnd = 21
        #expect(Frontmatter.find(in: note).map { NSRange($0.blockRange, in: note).upperBound } == blockEnd)
        func clamped(_ location: Int, _ length: Int) -> NSRange {
            EditingRules.selectionOutsideFrontmatter(NSRange(location: location, length: length), blockEnd: blockEnd)
        }
        #expect(clamped(0, 28) == NSRange(location: 21, length: 7))
        #expect(clamped(17, 11) == NSRange(location: 21, length: 7))
        #expect(clamped(0, 33) == NSRange(location: 21, length: 12))
        // From the body start, nothing is left.
        #expect(clamped(0, 21) == NSRange(location: 21, length: 0))
        #expect(clamped(20, 1) == NSRange(location: 21, length: 0))
        // A selection inside the block, like a search match, or in the body stays.
        #expect(clamped(4, 6) == NSRange(location: 4, length: 6))
        #expect(clamped(0, 20) == NSRange(location: 0, length: 20))
        #expect(clamped(21, 7) == NSRange(location: 21, length: 7))
        #expect(clamped(23, 0) == NSRange(location: 23, length: 0))
    }

    @Test func turnsBracketsIntoATask() {
        let edit = EditingRules.shortcut(in: "[]", at: 2, typing: " ")
        #expect(apply(edit, to: "[]") == "- [ ] ")
        #expect(edit?.caret == 6)
        #expect(EditingRules.shortcut(in: "a[]", at: 3, typing: " ") == nil)
    }
}

@Suite struct PropertiesTests {
    @Test func readsTheShapesObsidianWrites() {
        let text = """
        ---
        tags: [inicio, guia]
        aliases:
          - Home
          - "Início"
        status: em andamento
        empty:
        ---
        # Body
        """
        #expect(Frontmatter.properties(in: text) == [
            FrontmatterProperty(key: "tags", value: .list([.string("inicio"), .string("guia")]), values: ["inicio", "guia"]),
            FrontmatterProperty(key: "aliases", value: .list([.string("Home"), .string("Início")]), values: ["Home", "Início"]),
            FrontmatterProperty(key: "status", value: .string("em andamento"), values: ["em andamento"]),
            FrontmatterProperty(key: "empty", value: .null, values: []),
        ])
    }

    @Test func hasNoPropertiesWithoutFrontmatter() {
        #expect(Frontmatter.properties(in: "# Só texto").isEmpty)
    }
}
