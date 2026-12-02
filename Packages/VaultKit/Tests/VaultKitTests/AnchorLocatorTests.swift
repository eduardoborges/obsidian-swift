import Foundation
import Testing
@testable import VaultKit

@Suite struct AnchorLocatorTests {
    /// The anchor's lines and its first line number, or nil.
    private func locate(_ subpath: String, in text: String) -> (text: String, line: Int)? {
        guard let subpath = LinkSubpath(subpath), let anchor = AnchorLocator.locate(subpath, in: text) else { return nil }
        return (String(text[anchor.range]), anchor.line)
    }

    private let plan = """
    # Note
    ## Plan
    ### Week 1
    Run.
    ## Other plan
    ### Week 1
    Rest.
    ### Week 2
    """

    @Test func findsAHeadingByItsText() throws {
        let found = try #require(locate("Other plan", in: plan))
        #expect(found.text == "## Other plan")
        #expect(found.line == 4)
    }

    @Test func followsAHeadingPathIntoItsSection() {
        #expect(locate("Plan#Week 1", in: plan)?.line == 2)
        #expect(locate("Other plan#Week 1", in: plan)?.line == 5)
        // A heading further down the section counts too, not only a direct child.
        #expect(locate("Note#Week 2", in: plan)?.line == 7)
        // On its own, the first heading with the name wins.
        #expect(locate("Week 1", in: plan)?.line == 2)
    }

    @Test func fallsBackToTheLastHeadingWhenThePathDoesntMatch() {
        // Week 2 isn't under Plan, and nothing is called Renamed.
        #expect(locate("Plan#Week 2", in: plan)?.line == 7)
        #expect(locate("Renamed#Week 1", in: plan)?.line == 2)
    }

    @Test func missesAHeadingTheNoteDoesntHave() {
        #expect(locate("Week 3", in: plan) == nil)
        #expect(locate("Plan#Week 3", in: plan) == nil)
    }

    @Test func comparesHeadingsTheWayObsidianLinksThem() {
        let text = "## Q&A: Plans\n\n## Fase **2**\n\n## Fechada ##\n\n## Café\n"
        #expect(locate("q&a plans", in: text)?.line == 0)
        #expect(locate("Q&A: Plans", in: text)?.line == 0)
        #expect(locate("Fase 2", in: text)?.line == 2)
        #expect(locate("Fase **2**", in: text)?.line == 2)
        #expect(locate("Fechada", in: text)?.line == 4)
        // Typed with a decomposed accent, as a file name from Finder can be.
        #expect(locate("Cafe\u{301}", in: text)?.line == 6)
    }

    /// A link typed by hand can leave out the heading's punctuation, which Obsidian ignores when it scrolls.
    @Test func ignoresPunctuationLikeObsidian() {
        let text = "## O que é?\n\n## Plano (v2)\n\n## Prazo: 10/12\n\n## Don't panic\n"
        #expect(locate("O que é", in: text)?.line == 0)
        #expect(locate("Plano v2", in: text)?.line == 2)
        #expect(locate("Prazo 10 12", in: text)?.line == 4)
        // An apostrophe is part of the word.
        #expect(locate("Dont panic", in: text) == nil)
        #expect(locate("don't panic", in: text)?.line == 6)
    }

    @Test func skipsHeadingsInCode() {
        let text = "```\n# Fake\n```\n\n# Real\n"
        #expect(locate("Fake", in: text) == nil)
        #expect(locate("Real", in: text)?.line == 4)
    }

    @Test func skipsHeadingsAndBlockIDsInComments() {
        let text = "# Nota\n\n%%\n## Escondido\ntexto ^oculto\n%%\n\n## Visível\nfim ^fim\n"
        #expect(locate("Escondido", in: text) == nil)
        #expect(locate("Nota#Escondido", in: text) == nil)
        #expect(locate("^oculto", in: text) == nil)
        #expect(locate("Visível", in: text)?.line == 7)
        #expect(locate("^fim", in: text)?.text == "fim ^fim")
    }

    /// As in Obsidian, a block comment that nothing in its list item closes ends with the item.
    @Test func aCommentLeftOpenInAListItemEndsWithTheItem() {
        let text = "- %%\n  # List heading in comment\n  %%\n\n  %%\n## Indented open heading\n%%\n\n## Last\n"
        #expect(locate("List heading in comment", in: text) == nil)
        #expect(locate("Indented open heading", in: text)?.line == 5)
        #expect(locate("Last", in: text) == nil)
    }

    @Test func aHeadingInACommentDoesntEndTheSectionAbove() throws {
        let text = "## Plano\nantes\n%%\n## Escondido\n%%\ndepois\n## Outro\n"
        let section = try #require(AnchorLocator.section(under: ["Plano"], in: text))
        #expect(text[section] == "antes\n%%\n## Escondido\n%%\ndepois\n")
    }

    @Test func aLineWithAnotherPercentSignOpensNoBlockComment() {
        let text = "%% 50% pronto\n# Título\n[[Ligada]] ^blk\n\ntexto\n%%\n# Escondido\n"
        #expect(locate("Título", in: text)?.line == 1)
        #expect(locate("^blk", in: text)?.text == "[[Ligada]] ^blk")
        #expect(locate("Escondido", in: text) == nil)
    }

    /// Obsidian ends a paragraph where a block comment starts, so an id after the comment names only the text after it.
    @Test func anIDAfterABlockCommentNamesOnlyTheTextAfterIt() {
        let text = "linha\n%%\nnota\n%%\nmais texto ^abc123\n"
        #expect(locate("^abc123", in: text)?.text == "mais texto ^abc123")
        #expect(locate("^abc123", in: text)?.line == 4)
        #expect(locate("^xyz", in: "- item\n  %%\n  nota\n  %%\n  mais ^xyz\n")?.text == "  mais ^xyz")
    }

    @Test func readsAPercentPairInAFormulaAsText() {
        let text = "$$\n%% a\n$$\n\n# Depois\n\nfim ^fim\n"
        #expect(locate("Depois", in: text)?.line == 4)
        #expect(locate("^fim", in: text)?.line == 6)
    }

    @Test func findsAHeadingInsideACallout() {
        #expect(locate("Inside", in: "Text\n\n> [!note]\n> ## Inside\n> More\n")?.text == "> ## Inside")
    }

    @Test func countsTheFrontmatterLines() throws {
        let text = "---\ntitle: Plan\n---\n# Plan\n"
        let found = try #require(locate("Plan", in: text))
        #expect(found.text == "# Plan")
        #expect(found.line == 3)
    }

    @Test func leavesCRLFLineBreaksOutOfTheRange() throws {
        let text = "# A\r\n\r\n## B\r\nText ^id\r\n"
        let heading = try #require(locate("B", in: text))
        #expect(heading.text == "## B")
        #expect(heading.line == 2)
        #expect(locate("^id", in: text)?.text == "Text ^id")
    }

    @Test func coversBothLinesOfASetextHeading() throws {
        let found = try #require(locate("Plan", in: "Plan\n====\n\nText\n"))
        #expect(found.text == "Plan\n====")
        #expect(found.line == 0)
    }

    // MARK: Blocks

    private let references = """
    ---
    aliases: Fontes
    ---
    # Referências

    Material de apoio
    para o roteiro. ^apoio

    ## Leituras
    - [Clean Code](Leituras/Clean%20Code.md) para revisar ^clean-code
      - Capítulo 2 ^cap-2
    - Outro livro

    > Uma citação para guardar.

    ^citacao

    | Livro | Nota |
    | --- | --- |
    | Duna | 10 |

    ^tabela

    ```
    exemplo ^nao-e-bloco
    ```
    """

    @Test func findsTheParagraphABlockIDEnds() throws {
        let found = try #require(locate("^apoio", in: references))
        #expect(found.text == "Material de apoio\npara o roteiro. ^apoio")
        #expect(found.line == 5)
    }

    @Test func findsAListItemFromItsMarker() {
        #expect(locate("^clean-code", in: references)?.text == "- [Clean Code](Leituras/Clean%20Code.md) para revisar ^clean-code")
        #expect(locate("^cap-2", in: references)?.text == "  - Capítulo 2 ^cap-2")
    }

    @Test func aBlockIDOnItsOwnLineNamesTheBlockBefore() {
        #expect(locate("^citacao", in: references)?.text == "> Uma citação para guardar.")
        #expect(locate("^tabela", in: references)?.text == "| Livro | Nota |\n| --- | --- |\n| Duna | 10 |")
    }

    @Test func ignoresCaseInBlockIDs() {
        #expect(locate("^Apoio", in: references)?.line == 5)
    }

    @Test func missesBlockIDsInCodeAndOnesThatArentThere() {
        #expect(locate("^nao-e-bloco", in: references) == nil)
        #expect(locate("^sumiu", in: references) == nil)
    }

    /// `Navegação.md` holds the links a visual check follows.
    @Test func findsTheNavigationFixturesAnchors() throws {
        let text = try String(contentsOf: sampleVault.appending(path: "Navegação.md"), encoding: .utf8)
        let lines = text.components(separatedBy: "\n")
        let first = try #require(locate("Plano#Semana 2", in: text))
        let second = try #require(locate("Outro plano#Semana 2", in: text))
        #expect(first.text == "### Semana 2")
        #expect(second.text == "### Semana 2")
        #expect(first.line < second.line)
        #expect(lines[(first.line + 1)...].prefix(4).joined().contains("dez por cento"))
        #expect(lines[(second.line + 1)...].prefix(4).joined().contains("série de tiros"))
        #expect(locate("^resumo", in: text)?.text.hasSuffix("^resumo") == true)
        #expect(locate("Título que não existe", in: text) == nil)
    }

    /// Links as heading completion writes them, with the heading's Markdown, find the block reading view shows
    /// the heading in, and a heading path tells apart two headings with the same text.
    @Test(arguments: [
        ("Configuring `nginx`", "Configuring nginx", 2),
        ("Fase **2**", "Fase 2", 4),
        ("Q&A Plans", "Q&A: Plans", 6),
        ("Plan#Week 1", "Week 1", 9),
        ("Other#Week 1", "Week 1", 12),
    ])
    func findsTheReadingBlockOfAHeading(subpath: String, heading: String, index: Int) throws {
        let text = "# Top\nIntro\n## Configuring `nginx`\nx\n## Fase **2**\ny\n## Q&A: Plans\nz\n# Plan\n## Week 1\na\n# Other\n## Week 1\nb\n"
        let link = try #require(LinkSubpath(subpath))
        let found = try #require(AnchorLocator.readingBlockIndex(of: link, in: text))
        #expect(found == index)
        guard case .heading(_, let runs) = ReadingModel.blocks(for: text)[found] else {
            Issue.record("Block \(found) isn't a heading")
            return
        }
        #expect(runs.plainText == heading)
    }

    @Test func findsTheReadingBlockOfABlockID() throws {
        let text = "# A\nIntro\n\n- one\n- two ^item\n\nLast paragraph ^last\n"
        let blocks = ReadingModel.blocks(for: text)
        let item = try #require(AnchorLocator.readingBlockIndex(of: .block("item"), in: text))
        let last = try #require(AnchorLocator.readingBlockIndex(of: .block("last"), in: text))
        #expect(item == 2 && last == 3 && blocks.count == 4)
        #expect(AnchorLocator.readingBlockIndex(of: .block("missing"), in: text) == nil)
    }

    @Test func findsTheFixtureNotesBlocks() throws {
        let text = try String(contentsOf: sampleVault.appending(path: "Projetos/Referências.md"), encoding: .utf8)
        #expect(locate("^apoio", in: text)?.text.hasPrefix("Material de apoio") == true)
        #expect(locate("^citacao", in: text)?.text == "> Uma citação para guardar.")
        #expect(locate("Leituras", in: text)?.text == "## Leituras")
    }
}
