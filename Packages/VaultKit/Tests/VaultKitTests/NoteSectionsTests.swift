import Foundation
import Testing
@testable import VaultKit

@Suite struct NoteSectionsTests {
    /// The Markdown an embed of `subpath` shows, or nil.
    private func section(_ subpath: String?, in text: String) -> String? {
        NoteSections.section(subpath.flatMap(LinkSubpath.init), in: text)?.markdown
    }

    private let plan = """
    ---
    tags: [plano]
    ---
    # Plano

    Intro.

    ## Fase 1

    Começar.

    ### Semana 1

    Correr.

    ## Fase 2

    Descansar.

    """

    // MARK: Whole note

    @Test func theWholeNoteKeepsItsFrontmatterForReadingViewToLeaveOut() throws {
        let found = try #require(NoteSections.section(nil, in: plan))
        #expect(found.markdown == plan)
        #expect(plan[found.range].hasPrefix("# Plano"))
        let blocks = ReadingModel.blocks(for: found.markdown)
        #expect(blocks.first == .heading(level: 1, runs: [InlineRun(text: "Plano")]))
    }

    @Test func aBodyThatStartsWithARuleStaysARule() {
        let text = "---\na: 1\n---\n---\nDepois da linha.\n\n---\n"
        let blocks = ReadingModel.blocks(for: section(nil, in: text) ?? "")
        #expect(blocks.first == .rule)
    }

    @Test func anEmptyNoteShowsNothing() {
        #expect(section(nil, in: "") == "")
        #expect(ReadingModel.blocks(for: section(nil, in: "---\na: 1\n---\n") ?? "x").isEmpty)
    }

    // MARK: Headings

    @Test func aHeadingRunsToTheNextHeadingAtItsLevel() {
        #expect(section("Fase 1", in: plan) == "## Fase 1\n\nComeçar.\n\n### Semana 1\n\nCorrer.")
        #expect(section("Fase 2", in: plan) == "## Fase 2\n\nDescansar.")
    }

    @Test func aTopHeadingTakesEverythingUnderIt() {
        #expect(section("Plano", in: plan)?.hasSuffix("Descansar.") == true)
    }

    @Test func aSubheadingStopsAtAHigherHeading() {
        #expect(section("Semana 1", in: plan) == "### Semana 1\n\nCorrer.")
    }

    @Test func aHeadingPathNamesTheHeadingUnderTheOneBeforeIt() {
        let text = "## Ida\n### Dia 1\nPraia.\n## Volta\n### Dia 1\nEstrada.\n"
        #expect(section("Volta#Dia 1", in: text) == "### Dia 1\nEstrada.")
        #expect(section("Ida#Dia 1", in: text) == "### Dia 1\nPraia.")
        // Like a link, a path that doesn't match falls back to the first heading with the last name.
        #expect(section("Outra#Dia 1", in: text) == "### Dia 1\nPraia.")
    }

    @Test func aHeadingWithNothingUnderItShowsAlone() {
        #expect(section("Vazio", in: "## Vazio\n## Cheio\nTexto.") == "## Vazio")
    }

    @Test func headingsMatchAsLinksDo() {
        #expect(section("fase 2", in: plan) == "## Fase 2\n\nDescansar.")
    }

    @Test func aHeadingInCodeIsntAHeading() {
        #expect(section("Falso", in: "```\n## Falso\n```\n") == nil)
    }

    @Test func aMissingHeadingIsNil() {
        #expect(section("Fase 3", in: plan) == nil)
        #expect(section("Fase 1#Semana 9", in: plan) == nil)
    }

    @Test func aHeadingInsideACalloutDoesntEndTheSection() {
        let text = "## A\n\nAntes.\n\n> [!note] Resumo\n> ## Detalhe\n> Corpo do callout.\n\nDepois do callout.\n\n## B\nFim.\n"
        let found = section("A", in: text)
        #expect(found == "## A\n\nAntes.\n\n> [!note] Resumo\n> ## Detalhe\n> Corpo do callout.\n\nDepois do callout.")
        let blocks = ReadingModel.blocks(for: found ?? "")
        guard case .callout(let callout)? = blocks.dropLast().last else {
            Issue.record("No callout before the last paragraph")
            return
        }
        #expect(callout.blocks.count == 2)
        #expect(blocks.last == .paragraph([InlineRun(text: "Depois do callout.")]))
        // A lower heading in the callout was never in the way.
        let lower = text.replacing("> ## Detalhe", with: "> ### Detalhe")
        #expect(section("A", in: lower)?.hasSuffix("Depois do callout.") == true)
    }

    @Test func aHeadingInsideAListItemDoesntEndTheSection() {
        let text = "## A\n\n- item\n  ## Sub in list\n  more\n- item2\n\n## B\n"
        #expect(section("A", in: text) == "## A\n\n- item\n  ## Sub in list\n  more\n- item2")
    }

    /// Obsidian doesn't take a heading inside a quote, callout or list item for one, and cutting from it would start
    /// inside the quote or list and run out of it.
    @Test func aHeadingInsideAQuoteOrListItemHasNoSection() {
        #expect(section("H", in: "> [!note]\n> ## H\n> dentro\n\nfora\n\n## Depois\n") == nil)
        #expect(section("H", in: "- ## H\n  texto\n- item\n\nFora\n") == nil)
    }

    @Test func aHeadingInsideACalloutDoesntHideATopLevelOneWithItsName() {
        let text = "> [!note]\n> ## A\n> dentro\n\n## A\nFora.\n\n## B\n"
        #expect(section("A", in: text) == "## A\nFora.")
        #expect(section("Plano#A", in: "# Plano\n\n- ## A\n\n## A\nFora.\n") == "## A\nFora.")
        // A setext heading's section still starts at its text.
        #expect(section("A", in: "> ## A\n\nA\n===\nFora.\n") == "A\n===\nFora.")
    }

    // MARK: Blocks

    @Test func aParagraphEndingInItsID() {
        let text = "Antes.\n\nUma ideia que vale guardar. ^ideia\n\nDepois.\n"
        #expect(section("^ideia", in: text) == "Uma ideia que vale guardar. ^ideia")
        #expect(ReadingModel.blocks(for: section("^ideia", in: text) ?? "") == [
            .anchored(id: "ideia", block: .paragraph([InlineRun(text: "Uma ideia que vale guardar.")])),
        ])
    }

    @Test func aListItemComesWithTheItemsUnderIt() {
        let text = "- Primeiro\n- Segundo ^item\n  - Filho\n- Terceiro\n"
        #expect(section("^item", in: text) == "- Segundo ^item\n  - Filho")
    }

    @Test func aNestedListItemLosesItsIndentation() {
        // Four spaces would make the item a code block on its own.
        let text = "- Pai\n    - Filho ^fundo\n        - Neto\n"
        #expect(section("^fundo", in: text) == "- Filho ^fundo\n    - Neto")
        guard case .list(let list)? = ReadingModel.blocks(for: section("^fundo", in: text) ?? "").first else {
            Issue.record("Not a list")
            return
        }
        #expect(list.items.first?.blockID == "fundo")
    }

    @Test func aTaskKeepsItsBox() {
        let text = "- [ ] Comprar pão ^pao\n- [x] Feito\n"
        #expect(section("^pao", in: text) == "- [ ] Comprar pão ^pao")
    }

    @Test func aLineWithOnlyTheIDNamesTheListAboveIt() {
        let text = "Lista:\n\n- Um\n- Dois\n\n^lista\n\nDepois.\n"
        #expect(section("^lista", in: text) == "- Um\n- Dois")
    }

    @Test func theLineWithOnlyTheIDCanBeIndented() {
        let text = "# Nota\n\nIntro.\n\n- Um\n- Dois\n\n ^lista\n\nDepois.\n"
        #expect(section("^lista", in: text) == "- Um\n- Dois")
        #expect(AnchorLocator.locate(.block("lista"), in: text)?.line == 4)
        #expect(section("^d", in: "Antes.\n\n> [!tip] Dica\n> corpo\n\n ^d\n\nDepois.\n") == "> [!tip] Dica\n> corpo")
        #expect(section("^p", in: "Antes.\n\nTexto.\n\n   ^p\n\nDepois.\n") == "Texto.")
    }

    /// In a list item, the id's own line has to be indented to stay in the item.
    @Test func anIDLineInAListItemNamesTheBlockAboveIt() {
        let table = "- Pai\n\n  | a | b |\n  | - | - |\n  | 1 | 2 |\n\n  ^t\n"
        #expect(section("^t", in: table) == "| a | b |\n| - | - |\n| 1 | 2 |")
        #expect(section("^z", in: "- Pai\n  - filho\n\n  ^z\n") == "- filho")
    }

    @Test func aLineWithOnlyTheIDNamesTheCalloutAboveIt() {
        let text = "> [!tip] Dica\n> Beba água.\n\n^dica\n"
        #expect(section("^dica", in: text) == "> [!tip] Dica\n> Beba água.")
        guard case .callout(let callout)? = ReadingModel.blocks(for: section("^dica", in: text) ?? "").first else {
            Issue.record("Not a callout")
            return
        }
        #expect(callout.kind == "tip")
    }

    @Test func aQuoteWhoseLastLineEndsInTheIDIsTheQuote() {
        #expect(section("^citacao", in: "> Uma frase. ^citacao\n") == "> Uma frase. ^citacao")
    }

    @Test func anIDThatEndsAQuoteNamesTheWholeQuote() {
        let text = "> [!note] Nota\n> Primeiro parágrafo.\n>\n> Segundo parágrafo, com id. ^citacao\n"
        #expect(section("^citacao", in: text) == "> [!note] Nota\n> Primeiro parágrafo.\n>\n> Segundo parágrafo, com id. ^citacao")
    }

    @Test func aParagraphInAQuoteLosesTheQuoteMarks() {
        let text = "> Primeiro parágrafo, com id. ^dentro\n>\n> Segundo parágrafo.\n"
        #expect(section("^dentro", in: text) == "Primeiro parágrafo, com id. ^dentro")
    }

    @Test func aListItemInAQuoteLosesTheQuoteMarks() {
        let text = "> - Um ^um\n>   - Sub\n> - Dois\n"
        #expect(section("^um", in: text) == "- Um ^um\n  - Sub")
    }

    @Test func aTableBeforeAnIDLine() {
        let text = "| a | b |\n| - | - |\n| 1 | 2 |\n\n^tabela\n"
        #expect(section("^tabela", in: text) == "| a | b |\n| - | - |\n| 1 | 2 |")
        // Without a blank line the id is the table's last row, which reading view drops.
        let joined = "| a | b |\n| - | - |\n| 1 | 2 |\n^tabela\n"
        guard case .anchored(let id, .table(let table))? = ReadingModel.blocks(for: section("^tabela", in: joined) ?? "").first else {
            Issue.record("Not a table")
            return
        }
        #expect(id == "tabela")
        #expect(table.rows.count == 1)
    }

    @Test func blockIDsIgnoreCase() {
        #expect(section("^IDEIA", in: "Texto. ^ideia\n") == "Texto. ^ideia")
    }

    @Test func blockIDsCountTheFrontmatterLines() {
        let text = "---\na: 1\n---\nTexto. ^aqui\n"
        #expect(section("^aqui", in: text) == "Texto. ^aqui")
    }

    @Test func blockIDsKeepCRLF() {
        #expect(section("^item", in: "- Um ^item\r\n  - Dois\r\n- Três\r\n") == "- Um ^item\r\n  - Dois")
        #expect(section("^sub", in: "- Um\r\n    - Sub ^sub\r\n        - Neto\r\n") == "- Sub ^sub\r\n    - Neto")
    }

    @Test func aMissingBlockIsNil() {
        #expect(section("^nada", in: "Texto. ^algo\n") == nil)
        // In code, `^id` is text.
        #expect(section("^codigo", in: "```\nlinha ^codigo\n```\n") == nil)
    }

    @Test func findsWhatTheSampleVaultEmbeds() throws {
        let plan = try NoteStore.load(sampleVault.appending(path: "Plano de estudos.md")).text
        #expect(section("Fase 1#Semana 2", in: plan) == "### Semana 2\n\nProva curta na sexta.")
        #expect(section("^tarefa", in: plan) == "- Fazer os exercícios ^tarefa\n    - Os pares primeiro\n    - Depois os ímpares")
        #expect(section("^lista", in: plan) == "- Livro-texto\n- Lista de exercícios\n- Vídeos da disciplina")
        #expect(section("^aviso", in: plan) == "> [!warning] Atenção\n> A biblioteca fecha mais cedo em dezembro.")
        #expect(section("^tabela", in: plan)?.hasPrefix("| Dia | Matéria |") == true)
        #expect(section("Leitura", in: plan)?.hasSuffix("![[Duna]]") == true)
        #expect(section("Fase 9", in: plan) == nil)
        #expect(section("^sumiu", in: plan) == nil)
    }

    // MARK: Chains

    @Test func anEmbedShowsUntilItRepeats() throws {
        let root = EmbedChain(root: "A.md")
        guard case .show(let inner) = root.entering("B.md", subpath: nil) else {
            Issue.record("B should show")
            return
        }
        #expect(inner.depth == 1)
        #expect(inner.entering("A.md", subpath: nil) == .loop)
        #expect(inner.entering("B.md", subpath: nil) == .loop)
        // Another part of a note that shows is another embed.
        guard case .show = inner.entering("B.md", subpath: LinkSubpath("Plano")) else {
            Issue.record("A heading of B should show")
            return
        }
    }

    @Test func aNoteThatEmbedsItselfStopsAtOnce() {
        #expect(EmbedChain(root: "A.md").entering("A.md", subpath: nil) == .loop)
    }

    @Test func aHeadingIsTheSamePartWhateverItsCase() throws {
        guard case .show(let chain) = EmbedChain(root: "A.md").entering("A.md", subpath: LinkSubpath("Plano")) else {
            Issue.record("The heading should show")
            return
        }
        #expect(chain.entering("A.md", subpath: LinkSubpath("plano")) == .loop)
        #expect(chain.entering("A.md", subpath: LinkSubpath("^plano")) != .loop)
    }

    @Test func aChainStopsAtTheDepthLimit() {
        var chain = EmbedChain(root: "0.md")
        for level in 1...EmbedChain.maxDepth {
            guard case .show(let next) = chain.entering("\(level).md", subpath: nil) else {
                Issue.record("Level \(level) should show")
                return
            }
            chain = next
        }
        #expect(chain.depth == EmbedChain.maxDepth)
        #expect(chain.entering("deep.md", subpath: nil) == .tooDeep)
    }
}
