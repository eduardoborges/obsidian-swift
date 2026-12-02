import Foundation
import Testing
@testable import VaultKit

@Suite struct LinkUpdateTests {
    private static let files = [
        "Bem-vindo.md": "Comece pelo [[Treino]] e pelo [roteiro](Projetos/Roteiro%20do%20app.md).",
        "Áreas/Saúde/Treino.md": "---\nrelated: \"[[Dieta]]\"\n---\n# Semana atual\n",
        "Áreas/Saúde/Dieta.md": "Junto com o [[./Treino|treino]].",
        "Projetos/Roteiro do app.md": "Inclui ![[Treino#Semana atual]].",
        "Projetos/Sem links.md": "Nada aqui.",
    ]

    /// Indexes the vault, then runs `move` on disk and plans the update for it.
    private func plan(
        _ vault: TemporaryVault, skipping: Set<String> = [], move: (TemporaryVault) throws -> LinkRewriter
    ) async throws -> LinkUpdate {
        let index = VaultIndex()
        let entries = await index.currentEntries(for: try vault.tree().allFiles)
        let rewriter = try move(vault)
        return LinkUpdate(rewriter: rewriter, entries: entries, after: try vault.tree(), skipping: skipping)
    }

    @Test func rewritesEveryNoteThatLinksToARenamedNote() async throws {
        let vault = try TemporaryVault(Self.files)
        let update = try await plan(vault) { try $0.rename("Áreas/Saúde/Treino.md", to: "Força") }
        #expect(update.changes.map(\.file.path) == ["Bem-vindo.md", "Projetos/Roteiro do app.md", "Áreas/Saúde/Dieta.md"])
        #expect(update.linkCount == 3)

        let outcome = update.save()
        #expect(outcome.saved.count == 3)
        #expect(outcome.changedOnDisk.isEmpty)
        #expect(try vault.text("Bem-vindo.md") == "Comece pelo [[Força]] e pelo [roteiro](Projetos/Roteiro%20do%20app.md).")
        #expect(try vault.text("Áreas/Saúde/Dieta.md") == "Junto com o [[Força|treino]].")
        #expect(try vault.text("Projetos/Roteiro do app.md") == "Inclui ![[Força#Semana atual]].")
    }

    @Test func rewritesTheLinksThroughARenamedFolder() async throws {
        let vault = try TemporaryVault(Self.files)
        let update = try await plan(vault) { try $0.rename("Projetos", to: "Planos") }
        // Only the Markdown link has the folder in its path. The note inside links by name, which still works.
        #expect(update.changes.map(\.file.path) == ["Bem-vindo.md"])
        _ = update.save()
        #expect(try vault.text("Bem-vindo.md") == "Comece pelo [[Treino]] e pelo [roteiro](Roteiro%20do%20app.md).")
    }

    @Test func aNoteThatMovedFixesItsOwnLinks() async throws {
        let vault = try TemporaryVault(Self.files)
        let update = try await plan(vault) { try $0.move("Áreas/Saúde/Dieta.md", toFolder: "Projetos") }
        let change = try #require(update.changes.first { $0.oldPath == "Áreas/Saúde/Dieta.md" })
        #expect(change.file.path == "Projetos/Dieta.md")
        #expect(change.text == "Junto com o [[Treino|treino]].")
    }

    @Test func leavesAFileThatChangedSinceThePlan() async throws {
        let vault = try TemporaryVault(Self.files)
        let update = try await plan(vault) { try $0.rename("Áreas/Saúde/Treino.md", to: "Força") }
        try vault.write("Editado no Obsidian: [[Treino]]", to: "Bem-vindo.md")

        let outcome = update.save()
        #expect(outcome.changedOnDisk == ["Bem-vindo.md"])
        #expect(outcome.saved == ["Projetos/Roteiro do app.md", "Áreas/Saúde/Dieta.md"])
        #expect(try vault.text("Bem-vindo.md") == "Editado no Obsidian: [[Treino]]")
    }

    @Test func skipsTheNotesTheCallerRewrites() async throws {
        let vault = try TemporaryVault(Self.files)
        let update = try await plan(vault, skipping: ["Bem-vindo.md"]) { try $0.rename("Áreas/Saúde/Treino.md", to: "Força") }
        #expect(!update.changes.contains { $0.file.path == "Bem-vindo.md" })
        _ = update.save()
        #expect(try vault.text("Bem-vindo.md").contains("[[Treino]]"))
    }

    @Test func savesAllButTheFilesTheCallerChanges() async throws {
        let vault = try TemporaryVault(Self.files)
        let update = try await plan(vault) { try $0.rename("Áreas/Saúde/Treino.md", to: "Força") }
        let outcome = update.save(skipping: ["Bem-vindo.md"])
        #expect(outcome.saved == ["Projetos/Roteiro do app.md", "Áreas/Saúde/Dieta.md"])
        #expect(try vault.text("Bem-vindo.md").contains("[[Treino]]"))
    }

    @Test func leavesNotesThatLinkNothingTheMoveTook() async throws {
        let vault = try TemporaryVault(LinkRewriterTests.dailyNotes)
        // Both notes' links reach the other folder's daily note afterwards, which comes first now. Neither changes.
        let update = try await plan(vault) { try $0.rename("Trabalho", to: "W") }
        #expect(update.changes.isEmpty)
    }

    @Test func updatesTheLinksOfSeveralItemsMovedTogetherAtOnce() async throws {
        let vault = try TemporaryVault([
            "Índice.md": "Veja [a](Notas/A.md) e [b](Notas/B.md).",
            "Notas/A.md": "Junto com [[./B|B]] e [[./D|D]].",
            "Notas/B.md": "Volta para [a](A.md).",
            "Notas/D.md": "Fica.",
            "Arquivo/Leia-me.md": "",
        ])
        let update = try await plan(vault) { try $0.move(["Notas/A.md", "Notas/B.md"], toFolder: "Arquivo") }
        // A and B still reach each other, as they moved together. Only the link to D, which stayed, changes in A.
        #expect(update.changes.map(\.file.path) == ["Arquivo/A.md", "Índice.md"])
        #expect(update.changes.map(\.oldPath) == ["Notas/A.md", "Índice.md"])
        #expect(update.linkCount == 3)
        _ = update.save()
        #expect(try vault.text("Índice.md") == "Veja [a](A.md) e [b](B.md).")
        #expect(try vault.text("Arquivo/A.md") == "Junto com [[./B|B]] e [[D|D]].")
        #expect(try vault.text("Arquivo/B.md") == "Volta para [a](A.md).")
    }

    @Test func updatesTheLinksIntoAFolderAndAFileMovedTogether() async throws {
        let canvas = #"{"nodes":[{"id":"1","type":"file","file":"Notas/A.md","x":0,"y":0,"width":400,"height":400},{"id":"2","type":"file","file":"Solto.md","x":500,"y":0,"width":400,"height":400}],"edges":[]}"#
        let vault = try TemporaryVault([
            "Índice.md": "Veja [[Notas/A]] e [[Solto]].",
            "Notas/A.md": "Ao lado de [s](../Solto.md) e de [[../Fica|Fica]].",
            "Solto.md": "Também.",
            "Fica.md": "Fica.",
            "Quadro.canvas": canvas,
            "Arquivo/Leia-me.md": "",
        ])
        let update = try await plan(vault) { try $0.move(["Notas", "Solto.md"], toFolder: "Arquivo") }
        // The wikilinks still reach both by the end of their paths, and A's link to Solto moved with them.
        #expect(update.changes.map(\.file.path) == ["Arquivo/Notas/A.md", "Quadro.canvas"])
        #expect(update.changes.map(\.oldPath) == ["Notas/A.md", "Quadro.canvas"])
        #expect(update.linkCount == 3)
        _ = update.save()
        #expect(try vault.text("Arquivo/Notas/A.md") == "Ao lado de [s](../Solto.md) e de [[Fica|Fica]].")
        #expect(try vault.text("Quadro.canvas") == canvas
            .replacingOccurrences(of: "Notas/A.md", with: "Arquivo/Notas/A.md")
            .replacingOccurrences(of: "\"Solto.md\"", with: "\"Arquivo/Solto.md\""))
        #expect(try vault.text("Índice.md") == "Veja [[Notas/A]] e [[Solto]].")
    }

    @Test func aMoveNothingLinksToChangesNothing() async throws {
        let vault = try TemporaryVault(Self.files)
        let update = try await plan(vault) { try $0.rename("Projetos/Sem links.md", to: "Ainda sem links") }
        #expect(update.changes.isEmpty)
    }
}
