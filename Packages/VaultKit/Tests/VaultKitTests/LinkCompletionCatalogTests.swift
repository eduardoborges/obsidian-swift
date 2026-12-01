import Foundation
import Testing
@testable import VaultKit

@Suite struct LinkCompletionCatalogTests {
    static let files = vaultFiles([
        "💼 Trabalho/📁 Projetos/Roteiro do app.md",
        "💼 Trabalho/📁 Projetos/Ata.md",
        "Áreas/Saúde/Treino.md",
        "Arquivo/Roteiro velho.md",
        "Anexos/foto 1.png",
        "Leituras.base",
        "Nota.md",
    ])

    static let metadata: [String: NoteMetadata] = [
        "Áreas/Saúde/Treino.md": NoteMetadata(text: "---\naliases: [Academia]\ntags: [saude]\n---\n# Treino\n## Semana atual\n#ideia/visual"),
        "Nota.md": NoteMetadata(text: "## Plano\n## Semana que vem\n#ideia #projeto"),
        "💼 Trabalho/📁 Projetos/Ata.md": NoteMetadata(text: "#projeto #Ideia/visual"),
        "Arquivo/Roteiro velho.md": NoteMetadata(text: "## Semana velha\n#projeto"),
    ]

    let catalog = LinkCompletionCatalog(files: files, metadata: metadata, excluded: ExcludedFiles(["Arquivo/"]))

    @Test func ranksFilesByLettersInOrderWithExcludedFilesLast() {
        let rows = catalog.files(matching: "roteiro", limit: 10)
        #expect(rows.map(\.title) == ["Roteiro do app", "Roteiro velho"])
        #expect(rows.map(\.isExcluded) == [false, true])
        #expect(rows[0].highlights == Array(0..<7))
        // Letters in order anywhere in the path count too, as in `Projetos/Ata`.
        #expect(catalog.files(matching: "rot", limit: 10).map(\.title) == ["Roteiro do app", "Ata", "Roteiro velho"])
    }

    @Test func showsAttachmentsWithTheirExtension() {
        #expect(catalog.files(matching: "foto", limit: 10).map(\.title) == ["foto 1.png"])
        #expect(catalog.files(matching: "leituras.base", limit: 10).map(\.title) == ["Leituras.base"])
    }

    @Test func matchesAFolderAndHighlightsTheName() throws {
        let row = try #require(catalog.files(matching: "proj rot", limit: 10).first)
        #expect(row.title == "Roteiro do app")
        #expect(row.highlights == [0, 1, 2])
    }

    @Test func listsAliasesOnTheirOwnRow() throws {
        let row = try #require(catalog.files(matching: "acad", limit: 10).first)
        #expect(row.kind == .alias("Academia", file: Self.files[2]))
        #expect(row.highlights == [0, 1, 2, 3])
    }

    @Test func anEmptyQueryListsRecentFilesFirst() {
        let rows = catalog.files(matching: "", recent: ["Nota.md", "Anexos/foto 1.png"], limit: 3)
        #expect(rows.map(\.title) == ["Nota", "foto 1.png", "Ata"])
        // The excluded file comes last.
        #expect(catalog.files(matching: "", limit: 10).last?.title == "Roteiro velho")
    }

    @Test func searchesHeadingsAcrossTheVault() {
        let rows = catalog.headings(matching: "sem", limit: 10)
        #expect(rows.map(\.title) == ["Semana atual", "Semana que vem", "Semana velha"])
        #expect(rows.last?.isExcluded == true)
        #expect(catalog.headings(matching: "", limit: 10).isEmpty)
    }

    @Test func ranksOneNotesHeadingsAndBlocks() {
        let headings = NoteMetadata(text: "# Plano\n## Fase 1\n## Fase 2\n## Planilha").headings
        let note = Self.files[6]
        #expect(LinkCompletionCatalog.headings(headings, in: note, matching: "", limit: 10).map(\.title) == ["Plano", "Fase 1", "Fase 2", "Planilha"])
        #expect(LinkCompletionCatalog.headings(headings, in: note, matching: "plan", limit: 10).map(\.title) == ["Plano", "Planilha"])

        let blocks = NoteBlocks.blocks(in: "Comprar pão\n\n- ligar para o banco\n- pagar a conta")
        #expect(LinkCompletionCatalog.blocks(blocks, in: note, matching: "banco", limit: 10).map(\.title) == ["ligar para o banco"])
        #expect(LinkCompletionCatalog.blocks(blocks, in: note, matching: "", limit: 2).count == 2)
    }

    @Test func searchesBlocksAcrossTheVault() {
        let blocks = VaultBlockCatalog(notes: [
            VaultBlockCatalog.Note(file: Self.files[3], text: "Velho plano de treino"),
            VaultBlockCatalog.Note(file: Self.files[6], text: "Plano de treino novo\n\nOutra coisa"),
        ], excluded: ExcludedFiles(["Arquivo/"]))
        let rows = blocks.blocks(matching: "treino", limit: 10)
        #expect(rows.map(\.title) == ["Plano de treino novo", "Velho plano de treino"])
        #expect(rows.map(\.isExcluded) == [false, true])
        #expect(blocks.blocks(matching: "", limit: 10).isEmpty)
    }

    @Test func readsTheNoteBeingEditedFromTheEditor() {
        let saved = VaultBlockCatalog(notes: [
            VaultBlockCatalog.Note(file: Self.files[6], text: "Plano de treino\n\nTreino na sexta."),
            VaultBlockCatalog.Note(file: Self.files[2], text: "Treino de força"),
        ])
        let text = "Plano de treino novo\n\nTreino na sexta. [[^^treino"
        let caret = (text as NSString).range(of: "[[").location

        // The editor's text stands in for the saved one, and the block the link is typed in is left out.
        let rows = saved.editing(Self.files[6], text: text, caret: caret).blocks(matching: "treino", limit: 10)
        #expect(Set(rows.map(\.title)) == ["Plano de treino novo", "Treino de força"])
        let picked = rows.first { $0.title == "Plano de treino novo" }
        guard case .block(let block, let file) = picked?.kind else {
            Issue.record("no block row")
            return
        }
        #expect(file == Self.files[6])
        #expect(NoteBlocks.locate(block, in: text) == block)

        // A note the index doesn't have yet is searched too.
        let unsaved = saved.editing(Self.files[0], text: "Treino novo\n\n[[^^treino", caret: 13)
        #expect(Set(unsaved.blocks(matching: "treino", limit: 10).map(\.title)) == ["Treino novo", "Plano de treino", "Treino na sexta.", "Treino de força"])
    }

    @Test func ranksTagsByHowManyNotesHaveThem() {
        let rows = catalog.tags(matching: "e", limit: 10)
        // `ideia` counts the notes with `ideia/visual` too, in any case.
        #expect(rows.map(\.kind) == [.tag("ideia", count: 3), .tag("projeto", count: 3), .tag("ideia/visual", count: 2), .tag("saude", count: 1)])
        // A tag that starts with the query comes first.
        #expect(catalog.tags(matching: "i", limit: 10).map(\.title) == ["#ideia", "#ideia/visual"])
        #expect(catalog.tags(matching: "vis", limit: 10).first?.title == "#ideia/visual")
        #expect(catalog.tags(matching: "pro", limit: 10).first?.highlights == [1, 2, 3])
    }

    @Test func putsTheTagTypedInFullFirst() {
        let catalog = LinkCompletionCatalog(files: Self.files, metadata: [
            "Nota.md": NoteMetadata(text: "#dev"),
            "💼 Trabalho/📁 Projetos/Ata.md": NoteMetadata(text: "#development"),
            "Áreas/Saúde/Treino.md": NoteMetadata(text: "#development"),
        ])
        #expect(catalog.tags(matching: "dev", limit: 10).map(\.title) == ["#dev", "#development"])
        #expect(catalog.tags(matching: "de", limit: 10).map(\.title) == ["#development", "#dev"])
    }

    @Test func leavesOutTheTagsOfTheNoteBeingEdited() {
        let rows = catalog.tags(matching: "saude", excludingNote: "Áreas/Saúde/Treino.md", limit: 10)
        #expect(rows.isEmpty)
        #expect(catalog.tags(matching: "proj", excludingNote: "Nota.md", limit: 10).map(\.kind) == [.tag("projeto", count: 2)])
    }
}
