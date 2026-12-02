import Foundation
import Testing
@testable import VaultKit

/// The context at the end of `text`, or at its `‸`.
private func context(_ text: String) -> LinkCompletionContext? {
    let marker = text.range(of: "‸")
    let caret = marker.map { NSRange($0, in: text).location } ?? (text as NSString).length
    return LinkCompletion.context(in: text.replacingOccurrences(of: "‸", with: ""), caret: caret)
}

/// Whether the editor's list for the link or tag at the end of `text`, or at its `‸`, starts on its first row.
private func selectsFirstRow(_ text: String) -> Bool? {
    let marker = text.range(of: "‸")
    let caret = marker.map { NSRange($0, in: text).location } ?? (text as NSString).length
    let plain = text.replacingOccurrences(of: "‸", with: "")
    return LinkCompletion.context(in: plain, caret: caret).map {
        LinkCompletion.editorListSelectsFirstRow(for: $0, in: plain, caret: caret)
    }
}

@Suite struct LinkCompletionContextTests {
    @Test func selectsNoRowForABareLinkOrOneToAHeadingOrBlockHere() {
        #expect(selectsFirstRow("See [[") == false)
        #expect(selectsFirstRow("Foto: ![[") == false)
        #expect(selectsFirstRow("[[#") == false)
        #expect(selectsFirstRow("[[^") == false)
        #expect(selectsFirstRow("[[‸Treino]]") == false)
        #expect(selectsFirstRow("[[^pa") == true)
        #expect(selectsFirstRow("[[#^") == true)
        #expect(selectsFirstRow("[[^^") == true)
        #expect(selectsFirstRow("[[##") == true)
        #expect(selectsFirstRow("[[Treino#") == true)
        #expect(selectsFirstRow("[[B") == true)
        #expect(selectsFirstRow("[[ ") == true)
        #expect(selectsFirstRow("#gu") == true)
    }

    @Test func findsTheFileBeingLinked() throws {
        let link = try #require(context("See [[Tre"))
        #expect(link.kind == .file(query: "Tre"))
        #expect(link.range == NSRange(location: 4, length: 5))
        #expect(link.ending == .open)
        #expect(!link.isEmbed)
        #expect(context("[[")?.kind == .file(query: ""))
    }

    @Test func takesInTheBangOfAnEmbed() throws {
        let embed = try #require(context("Foto: ![[foto"))
        #expect(embed.isEmbed)
        #expect(embed.range == NSRange(location: 6, length: 7))
    }

    @Test func readsHeadingsAndBlocks() {
        #expect(context("[[Treino#Sem")?.kind == .heading(target: "Treino", query: "Sem"))
        #expect(context("[[Treino#")?.kind == .heading(target: "Treino", query: ""))
        #expect(context("[[Treino#^ab")?.kind == .block(target: "Treino", query: "ab"))
        #expect(context("[[#Pla")?.kind == .heading(target: "", query: "Pla"))
        #expect(context("[[#^x")?.kind == .block(target: "", query: "x"))
        #expect(context("[[^x")?.kind == .block(target: "", query: "x"))
        #expect(context("[[##pla")?.kind == .vaultHeading(query: "pla"))
        #expect(context("[[^^pla")?.kind == .vaultBlock(query: "pla"))
    }

    @Test func stopsAtAPipeAClosedLinkOrAnotherLine() {
        #expect(context("[[Treino|Aca") == nil)
        #expect(context("[[Treino\\|Aca") == nil)
        #expect(context("[[Treino]] and more") == nil)
        #expect(context("[[Tre\nnext") == nil)
    }

    @Test func staysOutOfCodeAndFrontmatter() {
        #expect(context("```\n[[Tre‸\n```") == nil)
        #expect(context("Run `[[Tre") == nil)
        #expect(context("Run `code` then [[Tre")?.kind == .file(query: "Tre"))
        #expect(context("---\nrelated: [[Tre‸\n---\nBody") == nil)
        #expect(context("---\na: 1\n---\n#ide")?.kind == .tag(query: "ide"))
    }

    @Test func takesInTheClosingBracketsAfterTheCaret() throws {
        let closed = try #require(context("[[Tre‸]] after"))
        #expect(closed.ending == .closed)
        #expect(closed.range == NSRange(location: 0, length: 7))

        // The caret inside an existing link's name: the rest of the name goes too.
        let inside = try #require(context("x [[Ro‸teiro]]"))
        #expect(inside.kind == .file(query: "Ro"))
        #expect(inside.range == NSRange(location: 2, length: 11))

        let aliased = try #require(context("[[Ro‸teiro|o app]]"))
        #expect(aliased.ending == .continued)
        #expect(aliased.range == NSRange(location: 0, length: 9))

        // In a table, the backslash before the `|` isn't part of the name.
        let escaped = try #require(context("| [[Ro‸teiro\\|o app]] |"))
        #expect(escaped.ending == .continued)
        #expect(escaped.range == NSRange(location: 2, length: 9))
        let beforePipe = try #require(context("| [[Roteiro\\‸|o app]] |"))
        #expect(beforePipe.kind == .file(query: "Roteiro"))
        #expect(beforePipe.range == NSRange(location: 2, length: 9))

        // Words after the caret that no `]]` closes stay.
        let open = try #require(context("[[‸some words"))
        #expect(open.ending == .open)
        #expect(open.range == NSRange(location: 0, length: 2))

        // A tag or a table cell later on the line isn't the rest of the link.
        let beforeTag = try #require(context("Reunião [[Tre‸ sobre #saude"))
        #expect(beforeTag.ending == .open)
        #expect(beforeTag.range == NSRange(location: 8, length: 5))
        #expect(context("| a | [[Tre‸ | b |")?.ending == .open)
        #expect(context("[[Tre‸ | b [[Outra]]")?.ending == .open)
    }

    @Test func countsUTF16() throws {
        let link = try #require(context("📓 Diário [[Diá"))
        #expect(link.range == NSRange(location: 10, length: 5))
    }

    @Test func notesATableRow() {
        #expect(context("| a | [[Tre")?.inTable == true)
        #expect(context("a [[Tre")?.inTable == false)
        #expect(context("> [!note]\n> | a | [[Tre")?.inTable == true)
        #expect(context("> a [[Tre")?.inTable == false)
    }

    @Test func findsATagAtTheStartOfAWord() throws {
        let tag = try #require(context("Some #pro"))
        #expect(tag.kind == .tag(query: "pro"))
        #expect(tag.range == NSRange(location: 5, length: 4))
        #expect(context("#pro")?.kind == .tag(query: "pro"))
        #expect(context("Idea #ideia/vi")?.kind == .tag(query: "ideia/vi"))
        #expect(context("Words #pro‸jeto more")?.range == NSRange(location: 6, length: 8))
    }

    @Test func leavesHeadingMarksAndOtherHashesAlone() {
        #expect(context("# ") == nil)
        #expect(context("## Plan") == nil)
        #expect(context("##pro") == nil)
        #expect(context("Some #") == nil)
        #expect(context("a#pro") == nil)
        #expect(context("https://x.com/#frag") == nil)
        #expect(context("Run `#pro") == nil)
        #expect(context("```\n#pro‸\n```") == nil)
    }
}

@Suite struct LinkCompletionInsertionTests {
    static let files = LinkCompletionCatalogTests.files
    let formatter = LinkFormatter(resolver: LinkResolver(tree: files))

    /// `text` with the pick made at its `‸`, or at its end.
    private func pick(_ suggestion: LinkSuggestion, in text: String, formatter: LinkFormatter? = nil, from notePath: String = "Nota.md", blockID: String? = nil) throws -> String {
        let marker = text.range(of: "‸")
        let plain = text.replacingOccurrences(of: "‸", with: "")
        let caret = marker.map { NSRange($0, in: text).location } ?? (plain as NSString).length
        let context = try #require(LinkCompletion.context(in: plain, caret: caret))
        let edit = context.insertion(of: suggestion, in: plain, formatter: formatter ?? self.formatter, notePath: notePath, blockID: blockID)
        let result = TextEdit.applying([edit], to: plain)
        // The caret ends up after what the pick wrote.
        #expect(edit.caret == edit.range.location + (edit.replacement as NSString).length)
        return result
    }

    private var treino: VaultItem { Self.files[2] }

    @Test func writesAFileLink() throws {
        #expect(try pick(LinkSuggestion(kind: .file(treino)), in: "Ver [[Tre") == "Ver [[Treino]]")
        #expect(try pick(LinkSuggestion(kind: .file(Self.files[4])), in: "![[fo") == "![[foto 1.png]]")
        #expect(try pick(LinkSuggestion(kind: .file(Self.files[5])), in: "[[Lei") == "[[Leituras.base]]")
    }

    @Test func doesNotDoubleTheClosingBrackets() throws {
        #expect(try pick(LinkSuggestion(kind: .file(treino)), in: "[[Tre‸]] depois") == "[[Treino]] depois")
        #expect(try pick(LinkSuggestion(kind: .file(treino)), in: "[[Tr‸eino velho]]") == "[[Treino]]")
        #expect(try pick(LinkSuggestion(kind: .file(treino)), in: "[[Tr‸e|academia]]") == "[[Treino|academia]]")
        #expect(try pick(LinkSuggestion(kind: .file(treino)), in: "[[Tr‸e#Semana]]") == "[[Treino#Semana]]")
        #expect(try pick(LinkSuggestion(kind: .file(treino)), in: "Reunião [[Tre‸ sobre #saude") == "Reunião [[Treino]] sobre #saude")
        #expect(try pick(LinkSuggestion(kind: .alias("Academia", file: treino)), in: "| a | [[Tre‸ | b |") == "| a | [[Treino\\|Academia]] | b |")
    }

    @Test func keepsTheBackslashOfAPipeInATable() throws {
        let file = LinkSuggestion(kind: .file(treino))
        #expect(try pick(file, in: "| a | [[Treix‸no\\|Academia]] | b |") == "| a | [[Treino\\|Academia]] | b |")
        #expect(try pick(file, in: "| a | [[Tre\\‸|Academia]] | b |") == "| a | [[Treino\\|Academia]] | b |")
        let heading = LinkSuggestion(kind: .heading(.init(level: 2, text: "Semana atual"), file: treino))
        #expect(try pick(heading, in: "| a | [[Treino#Sem‸ana\\|x]] | b |") == "| a | [[Treino#Semana atual\\|x]] | b |")
    }

    @Test func followsTheLinkSettings() throws {
        let markdown = LinkFormatter(resolver: LinkResolver(tree: Self.files), format: .shortest, usesMarkdownLinks: true)
        #expect(try pick(LinkSuggestion(kind: .file(treino)), in: "[[Tre", formatter: markdown) == "[Treino](Treino.md)")
        #expect(try pick(LinkSuggestion(kind: .file(treino)), in: "[[Tre‸]]", formatter: markdown) == "[Treino](Treino.md)")
        let absolute = LinkFormatter(resolver: LinkResolver(tree: Self.files), format: .absolute)
        #expect(try pick(LinkSuggestion(kind: .file(treino)), in: "[[Tre", formatter: absolute) == "[[Áreas/Saúde/Treino]]")
        let relative = LinkFormatter(resolver: LinkResolver(tree: Self.files), format: .relative)
        #expect(try pick(LinkSuggestion(kind: .file(Self.files[1])), in: "[[At", formatter: relative, from: "💼 Trabalho/📁 Projetos/Roteiro do app.md") == "[[Ata]]")
    }

    @Test func writesAnAliasAsTheDisplayText() throws {
        #expect(try pick(LinkSuggestion(kind: .alias("Academia", file: treino)), in: "[[acad") == "[[Treino|Academia]]")
        #expect(try pick(LinkSuggestion(kind: .alias("Academia", file: treino)), in: "| x | [[acad") == "| x | [[Treino\\|Academia]]")
        #expect(try pick(LinkSuggestion(kind: .alias("Academia", file: treino)), in: "> | x | [[acad") == "> | x | [[Treino\\|Academia]]")
    }

    @Test func appendsTheHeading() throws {
        #expect(try pick(LinkSuggestion(kind: .heading(.init(level: 2, text: "Semana atual"), file: treino)), in: "[[Treino#sem") == "[[Treino#Semana atual]]")
        #expect(try pick(LinkSuggestion(kind: .heading(.init(level: 2, text: "Semana atual"), file: treino)), in: "[[##sem") == "[[Treino#Semana atual]]")
        // A heading in the note being edited leaves the note out.
        #expect(try pick(LinkSuggestion(kind: .heading(.init(level: 2, text: "Plano"), file: Self.files[6])), in: "[[#pla") == "[[#Plano]]")
    }

    @Test func writesAHeadingWithLinkSyntaxSoItStillResolves() throws {
        let heading = "Q&A [draft] | v2 #1"
        let written = try pick(LinkSuggestion(kind: .heading(.init(level: 2, text: heading), file: treino)), in: "[[Treino#q")
        #expect(written == "[[Treino#Q&A draft v2 1]]")
        let link = try #require(InlineScanner.matches(in: written).first)
        guard case .wikiLink(let wikiLink) = link.kind, let subpath = wikiLink.subpath else {
            Issue.record("not a link: \(written)")
            return
        }
        #expect(AnchorLocator.locate(subpath, in: "# Treino\n## \(heading)\ntext") != nil)
    }

    /// The link names the heading as the note writes it: its Markdown and straight quotes, which reading view
    /// shows otherwise, stay.
    @Test func writesTheHeadingAsTheNoteWritesIt() throws {
        let headings: [(source: String, link: String)] = [
            ("What's next...", "What's next..."),
            ("Say \"hi\"", "Say \"hi\""),
            ("A -- B", "A -- B"),
            ("The _important_ part", "The _important_ part"),
            ("[Docs](https://example.com) setup", "Docs (https://example.com) setup"),
            ("Fase **2** ##", "Fase **2**"),
        ]
        for (source, expected) in headings {
            let note = "# Treino\n## \(source)\ntext"
            let heading = try #require(NoteMetadata(text: note).headings.last)
            let written = try pick(LinkSuggestion(kind: .heading(heading, file: treino)), in: "[[Treino#q")
            #expect(written == "[[Treino#\(expected)]]")
            let link = try #require(InlineScanner.matches(in: written).first)
            guard case .wikiLink(let wikiLink) = link.kind, let subpath = wikiLink.subpath else {
                Issue.record("not a link: \(written)")
                continue
            }
            #expect(AnchorLocator.locate(subpath, in: note)?.line == 1, "\(written)")
        }
    }

    @Test func linksABlockByItsId() throws {
        let block = NoteBlock(text: "Some text", id: "abc", range: NSRange(location: 0, length: 9), placement: .endOfLine)
        #expect(try pick(LinkSuggestion(kind: .block(block, file: treino)), in: "[[Treino#^so") == "[[Treino#^abc]]")
        let fresh = NoteBlock(text: "Some text", id: nil, range: NSRange(location: 0, length: 9), placement: .endOfLine)
        #expect(try pick(LinkSuggestion(kind: .block(fresh, file: treino)), in: "[[^^some", blockID: "1a2b3c") == "[[Treino#^1a2b3c]]")
        #expect(try pick(LinkSuggestion(kind: .block(fresh, file: Self.files[6])), in: "[[^so", blockID: "1a2b3c") == "[[#^1a2b3c]]")
    }

    @Test func writesATagWithASpaceAfterIt() throws {
        #expect(try pick(LinkSuggestion(kind: .tag("projeto", count: 3)), in: "Hoje #pro") == "Hoje #projeto ")
        #expect(try pick(LinkSuggestion(kind: .tag("projeto", count: 3)), in: "Hoje #pro‸ e mais") == "Hoje #projeto e mais")
        #expect(try pick(LinkSuggestion(kind: .tag("ideia/visual", count: 2)), in: "#ide‸ia x") == "#ideia/visual x")
    }
}


@Suite struct PropertyLinkCompletionTests {
    static let files = LinkCompletionCatalogTests.files
    let formatter = LinkFormatter(resolver: LinkResolver(tree: files))

    /// The link context of a property's field holding `text`, with the caret at its `‸` or at its end.
    private func context(_ text: String) -> LinkCompletionContext? {
        let marker = text.range(of: "‸")
        let plain = text.replacingOccurrences(of: "‸", with: "")
        let caret = marker.map { NSRange($0, in: text).location } ?? (plain as NSString).length
        return LinkCompletion.propertyLinkContext(in: plain, caret: caret)
    }

    @Test func suggestsOnlyOnceTheValueStartsALink() throws {
        let link = try #require(context("[[Tre"))
        #expect(link.kind == .file(query: "Tre"))
        #expect(link.range == NSRange(location: 0, length: 5))
        #expect(link.ending == .open)
        #expect(context("[[")?.kind == .file(query: ""))
        #expect(context("See [[Tre") == nil)
        #expect(context(" [[Tre") == nil)
        #expect(context("![[foto") == nil)
        #expect(context("Treino") == nil)
    }

    @Test func readsUpToTheCaretOrTheClosingBrackets() throws {
        #expect(context("[[Treino]]")?.kind == .file(query: "Treino"))
        #expect(context("[[Tre‸ino]]")?.kind == .file(query: "Tre"))
        #expect(context("[‸[Treino]]")?.kind == .file(query: ""))
        let closed = try #require(context("[[Treino]] and more"))
        // A pick replaces the whole value.
        #expect(closed.range == NSRange(location: 0, length: 19))
    }

    @Test func readsHeadingsAndBlocks() {
        #expect(context("[[Treino#Sem")?.kind == .heading(target: "Treino", query: "Sem"))
        #expect(context("[[Treino#‸]]")?.kind == .heading(target: "Treino", query: ""))
        #expect(context("[[Treino#^ab")?.kind == .block(target: "Treino", query: "ab"))
        #expect(context("[[#Pla")?.kind == .heading(target: "", query: "Pla"))
        #expect(context("[[^x")?.kind == .block(target: "", query: "x"))
        #expect(context("[[##pla")?.kind == .vaultHeading(query: "pla"))
        #expect(context("[[^^pla")?.kind == .vaultBlock(query: "pla"))
    }

    @Test func selectsNoRowForABareLinkOrABlockLink() {
        #expect(!LinkCompletion.propertyLinkListSelectsFirstRow(for: "[["))
        #expect(!LinkCompletion.propertyLinkListSelectsFirstRow(for: "[[^"))
        #expect(!LinkCompletion.propertyLinkListSelectsFirstRow(for: "[[^para"))
        #expect(!LinkCompletion.propertyLinkListSelectsFirstRow(for: "[[^^para"))
        #expect(LinkCompletion.propertyLinkListSelectsFirstRow(for: "[[T"))
        #expect(LinkCompletion.propertyLinkListSelectsFirstRow(for: "[[#Pla"))
        #expect(LinkCompletion.propertyLinkListSelectsFirstRow(for: "[[#^ab"))
        #expect(LinkCompletion.propertyLinkListSelectsFirstRow(for: "[[Treino#^ab"))
    }

    @Test func stopsAtAPipe() {
        #expect(context("[[Treino|Aca") == nil)
        #expect(context("[[Tre[x") == nil)
    }

    @Test func readsTheTagTypedInTheTagsField() throws {
        let tag = try #require(LinkCompletion.propertyTagContext(in: "proj"))
        #expect(tag.kind == .tag(query: "proj"))
        #expect(tag.range == NSRange(location: 0, length: 4))
        #expect(LinkCompletion.propertyTagContext(in: "#ideia/vi")?.kind == .tag(query: "ideia/vi"))
        #expect(LinkCompletion.propertyTagContext(in: "#ideia/vi")?.range == NSRange(location: 0, length: 9))
        #expect(LinkCompletion.propertyTagContext(in: "") == nil)
        #expect(LinkCompletion.propertyTagContext(in: "#") == nil)
        #expect(LinkCompletion.propertyTagContext(in: "  ") == nil)
    }

    @Test func writesTheWholeValue() throws {
        let treino = Self.files[2]
        let file = LinkSuggestion(kind: .file(treino))
        #expect(try #require(context("[[Tre")).propertyValue(of: file, in: "[[Tre", formatter: formatter, notePath: "Nota.md") == "[[Treino]]")
        #expect(try #require(context("[[Tr‸eino velho]]")).propertyValue(of: file, in: "[[Treino velho]]", formatter: formatter, notePath: "Nota.md") == "[[Treino]]")
        let alias = LinkSuggestion(kind: .alias("Academia", file: treino))
        #expect(try #require(context("[[acad")).propertyValue(of: alias, in: "[[acad", formatter: formatter, notePath: "Nota.md") == "[[Treino|Academia]]")
        let heading = LinkSuggestion(kind: .heading(.init(level: 2, text: "Plano"), file: Self.files[6]))
        #expect(try #require(context("[[#Pl")).propertyValue(of: heading, in: "[[#Pl", formatter: formatter, notePath: "Nota.md") == "[[#Plano]]")
        let tag = LinkSuggestion(kind: .tag("ideia/visual", count: 2))
        #expect(try #require(LinkCompletion.propertyTagContext(in: "#ide")).propertyValue(of: tag, in: "#ide", formatter: formatter, notePath: "Nota.md") == "ideia/visual")
    }

    @Test func closesALinkLeftOpen() {
        #expect(LinkCompletion.closingPropertyLink("[[Nova ideia") == "[[Nova ideia]]")
        #expect(LinkCompletion.closingPropertyLink("[[Treino]]") == "[[Treino]]")
        #expect(LinkCompletion.closingPropertyLink("Treino") == "Treino")
    }
}
