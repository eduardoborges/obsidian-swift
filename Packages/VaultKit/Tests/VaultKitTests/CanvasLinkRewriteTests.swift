import Foundation
import Testing
@testable import VaultKit

@Suite struct CanvasLinkRewriteTests {
    private func rewriter(_ move: FileMove) throws -> LinkRewriter {
        let tree = try VaultScanner.scan(sampleVault)
        return LinkRewriter(move: move, before: LinkResolver(tree: tree), after: LinkResolver(tree: tree.applying(move, root: sampleVault)))
    }

    private func canvas(_ path: String) throws -> String {
        try String(contentsOf: sampleVault.appending(path: path), encoding: .utf8)
    }

    @Test func movesTheCardsPathsAndNothingElse() throws {
        let text = try canvas("Projetos/Mapa do app.canvas")
        let rewrite = try #require(try rewriter(FileMove(source: "Áreas/Saúde/Treino.md", destination: "Áreas/Saúde/Força.md")).rewriteCanvas(text))
        #expect(rewrite.linkCount == 1)
        #expect(rewrite.text == text.replacingOccurrences(of: #""file":"Áreas/Saúde/Treino.md""#, with: #""file":"Áreas/Saúde/Força.md""#))
        // The subpath stays, and so does the wikilink in a text card.
        #expect(rewrite.text.contains(##""subpath":"#Semana atual""##))
    }

    @Test func movesGroupBackgroundsAndEveryPathInAFolder() throws {
        let text = try canvas("Projetos/Mapa do app.canvas")
        let rewrite = try #require(try rewriter(FileMove(source: "Anexos", destination: "Arquivos/Anexos")).rewriteCanvas(text))
        // The image card and the group's background.
        #expect(rewrite.linkCount == 2)
        #expect(rewrite.text == text.replacingOccurrences(of: #""Anexos/grafico-cargas.png""#, with: #""Arquivos/Anexos/grafico-cargas.png""#))
    }

    @Test func readsEscapesAndWritesThePathPlainly() throws {
        let text = """
        {
          "nodes": [
            { "id": "a", "type": "file", "file": "Projetos\\/Refer\\u00eancias.md", "x": 0, "y": 0 },
            { "id": "b", "type": "text", "text": "Projetos/Referências.md", "file": "Projetos/Referências.md" }
          ],
          "edges": [], "file": "Projetos/Referências.md"
        }
        """
        let rewrite = try #require(try rewriter(FileMove(source: "Projetos/Referências.md", destination: "Projetos/Fontes.md")).rewriteCanvas(text))
        // A text card's own `file` key counts too, as it is a node's key. The top-level one doesn't.
        #expect(rewrite.text == """
        {
          "nodes": [
            { "id": "a", "type": "file", "file": "Projetos/Fontes.md", "x": 0, "y": 0 },
            { "id": "b", "type": "text", "text": "Projetos/Referências.md", "file": "Projetos/Fontes.md" }
          ],
          "edges": [], "file": "Projetos/Referências.md"
        }
        """)
    }

    @Test func leavesACanvasThatIsntJSON() throws {
        #expect(try rewriter(FileMove(source: "Bem-vindo.md", destination: "Olá.md")).rewriteCanvas(#"{"nodes":[{"file":"Bem-vindo.md"}"#) == nil)
    }

    @Test func aLinkUpdateRewritesTheCanvasesToo() async throws {
        let vault = try TemporaryVault([
            "Treino.md": "",
            "Mapa.canvas": #"{"nodes":[{"id":"a","type":"file","file":"Treino.md","x":0,"y":0,"width":400,"height":400}],"edges":[]}"#,
        ])
        let entries = await VaultIndex().currentEntries(for: try vault.tree().allFiles)
        let rewriter = try vault.rename("Treino.md", to: "Força")
        let update = LinkUpdate(rewriter: rewriter, entries: entries, after: try vault.tree())
        #expect(update.changes.map(\.file.path) == ["Mapa.canvas"])
        _ = update.save()
        #expect(try vault.text("Mapa.canvas") == #"{"nodes":[{"id":"a","type":"file","file":"Força.md","x":0,"y":0,"width":400,"height":400}],"edges":[]}"#)
    }
}
