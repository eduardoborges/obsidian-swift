import Foundation
import Testing
@testable import VaultKit

@Suite struct NoteMetadataTests {
    func metadata(_ path: String) throws -> NoteMetadata {
        NoteMetadata(text: try NoteStore.load(sampleVault.appending(path: path)).text)
    }

    @Test func findsWikilinksMarkdownLinksAndEmbeds() throws {
        #expect(try metadata("Bem-vindo.md").links == [
            IndexedLink(source: .wikiLink, target: "Roteiro do app"),
            IndexedLink(source: .wikiLink, target: "2026-11-29"),
            IndexedLink(source: .wikiLink, target: "Saúde/Treino", subpath: "Semana atual"),
            IndexedLink(source: .wikiLink, target: "Ideias soltas"),
            IndexedLink(source: .markdownLink, target: "Projetos/Roteiro%20do%20app.md"),
        ])
        #expect(try metadata("Áreas/Saúde/Treino.md").links == [
            IndexedLink(source: .wikiLink, target: "2026-11-29"),
            IndexedLink(source: .wikiLink, target: "grafico-cargas.png", isEmbed: true),
        ])
    }

    @Test func skipsWebLinksAndAddsLinksInProperties() throws {
        #expect(try metadata("Projetos/Referências.md").links == [
            IndexedLink(source: .wikiLink, target: "Roteiro do app", subpath: "Fase 2"),
            IndexedLink(source: .markdownLink, target: "Leituras/Clean%20Code.md"),
            IndexedLink(source: .markdownLink, target: "Anexos/grafico-cargas.png", isEmbed: true),
            IndexedLink(source: .property(key: "relacionado"), target: "Roteiro do app"),
        ])
    }

    @Test func readsAnAliasBehindAnEscapedPipe() {
        let table = "| Nota | Obs |\n| --- | --- |\n| [[Bem-vindo\\|Home]] | x |\n"
        #expect(NoteMetadata(text: table).links == [IndexedLink(source: .wikiLink, target: "Bem-vindo")])
    }

    @Test func ignoresLinksAndTagsInCode() throws {
        let ideias = try metadata("Ideias soltas.md")
        #expect(ideias.links == [IndexedLink(source: .wikiLink, target: "Nota que não existe")])
        #expect(ideias.tags == ["ideia", "ideia/visual"])
    }

    @Test func readsTagsFromFrontmatterAndText() throws {
        #expect(try metadata("Bem-vindo.md").tags == ["inicio", "guia", "guia/inicio"])
        #expect(try metadata("Diário/2026-11-29.md").tags == ["diario", "diario/novembro"])
        #expect(try metadata("Projetos/Roteiro do app.md").tags == ["projeto", "gpui", "tags"])
        #expect(NoteMetadata(text: "---\ntags: \"#um, dois tres\"\n---\n#Um de novo").tags == ["um", "dois", "tres"])
    }

    @Test func nestedTagsCountTheirParents() throws {
        #expect(try metadata("Projetos/Referências.md").nestedTags == ["projeto", "projeto/pesquisa", "leitura", "leitura/tecnica"])
    }

    @Test func listsHeadings() throws {
        #expect(try metadata("Projetos/Roteiro do app.md").headings == [
            .init(level: 1, text: "Roteiro do app"),
            .init(level: 2, text: "Fase 1"),
            .init(level: 2, text: "Fase 2"),
        ])
        #expect(try metadata("Rascunho vazio.md").headings == [])
    }

    @Test func findsBlockIDsOutsideCode() throws {
        #expect(try metadata("Projetos/Referências.md").blockIDs == ["apoio", "clean-code", "citacao"])
        #expect(NoteMetadata(text: "a^b no\nsim ^ok  \n`x ^codigo`").blockIDs == ["ok"])
    }

    /// Obsidian's metadata cache reads the links and tags in a comment, but a block comment has no headings or
    /// blocks of its own.
    @Test func countsTheLinksAndTagsInACommentButNotItsHeadingsOrBlockIDs() {
        let text = """
        # Visível

        Linha %%[[Oculto]] #escondida ![[Figura.png]]%% com [[Aberto]] #visivel

        %%
        # Dentro do bloco
        [[No bloco]] #nobloco [md](Alvo.md)
        id escondido ^bloqueado
        %%

        ## Título %%com nota%% fim

        Parágrafo com id ^real
        """
        let metadata = NoteMetadata(text: text)
        #expect(metadata.headings.map(\.text) == ["Visível", "Título %%com nota%% fim"])
        #expect(metadata.blockIDs == ["real"])
        #expect(metadata.links.map(\.target) == ["Oculto", "Figura.png", "Aberto", "No bloco", "Alvo.md"])
        #expect(metadata.tags == ["escondida", "visivel", "nobloco"])
    }

    @Test func countsWhatComesAfterAComment() {
        // A block comment ends the paragraph above it, and the text after its closing `%%` is a block of its own.
        let text = "texto\n%%\n## Depois do texto\noculto ^oculto\n%%\n\n%%\ncomentário\n%% visível ^visivel\n\n## Real\n"
        let metadata = NoteMetadata(text: text)
        #expect(metadata.headings.map(\.text) == ["Real"])
        #expect(metadata.blockIDs == ["visivel"])
    }

    @Test func anUnclosedCommentHidesTheHeadingsAfterItButNotTheLinks() {
        let metadata = NoteMetadata(text: "# Antes\n\n%%\n# Depois\n[[Ligada]] ^depois\n")
        #expect(metadata.headings.map(\.text) == ["Antes"])
        #expect(metadata.blockIDs == [])
        #expect(metadata.links.map(\.target) == ["Ligada"])
    }

    @Test func aLineWithAnotherPercentSignOpensNoBlockComment() {
        let metadata = NoteMetadata(text: "%% 50% pronto\n# Título\n[[Ligada]] ^blk\n\ntexto\n%%\n# Escondido\n")
        #expect(metadata.headings.map(\.text) == ["Título"])
        #expect(metadata.blockIDs == ["blk"])
    }

    @Test func readsAPercentPairInAFormulaAsText() {
        let metadata = NoteMetadata(text: "$$\n%% a\n$$\n\n# Depois\n\nfim ^fim\n")
        #expect(metadata.headings.map(\.text) == ["Depois"])
        #expect(metadata.blockIDs == ["fim"])
    }

    @Test func leavesOutTheFixturesHiddenHeadingAndBlockID() throws {
        let metadata = try metadata("Projetos/Revisão de PRs.md")
        #expect(metadata.headings.map(\.text) == ["Revisão de PRs"])
        #expect(metadata.blockIDs == ["pr-13", "resumo", "citacao"])
        #expect(metadata.links.map(\.target) == ["Modelos"])
        #expect(metadata.tags == ["projeto", "rascunho"])
    }

    @Test func readsAliasesAsListOrText() throws {
        #expect(try metadata("Bem-vindo.md").aliases == ["Home", "Início"])
        #expect(try metadata("Áreas/Saúde/Treino.md").aliases == ["Academia"])
        #expect(try metadata("Projetos/Referências.md").aliases == ["Fontes", "Bibliografia"])
    }

    @Test func keepsACommaInsideAnAliasListItem() {
        #expect(NoteMetadata(text: "---\naliases:\n  - \"Doe, John\"\n  - JD\n---\n").aliases == ["Doe, John", "JD"])
        #expect(NoteMetadata(text: "---\naliases: [\"Doe, John\"]\n---\n").aliases == ["Doe, John"])
        #expect(NoteMetadata(text: "---\nalias: Doe, John\n---\n").aliases == ["Doe", "John"])
    }
}
