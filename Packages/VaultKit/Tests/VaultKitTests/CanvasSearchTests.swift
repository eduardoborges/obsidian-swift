import Foundation
import Testing
@testable import VaultKit

@Suite struct CanvasSearchTests {
    private static let board = """
        {
            "nodes": [
                {"id": "lower", "type": "text", "text": "Segunda linha\\nUm plano de #ideia/visual", "x": 0, "y": 300, "width": 200, "height": 100},
                {"id": "right", "type": "text", "text": "Plano B", "x": 400, "y": 0, "width": 200, "height": 100},
                {"id": "left", "type": "text", "text": "Plano A, com [[Bem-vindo]]", "x": 0, "y": 0, "width": 200, "height": 100},
                {"id": "file", "type": "file", "file": "Projetos/Orçamento.md", "x": 0, "y": 600, "width": 200, "height": 100},
                {"id": "page", "type": "link", "url": "https://example.com/tabela", "x": 400, "y": 600, "width": 200, "height": 100},
                {"id": "group", "type": "group", "label": "Fase final", "x": -50, "y": -50, "width": 800, "height": 900}
            ],
            "edges": [
                {"id": "edge", "fromNode": "left", "toNode": "right", "label": "depois"}
            ]
        }
        """

    private func item(_ path: String) -> VaultItem {
        let kind: VaultItem.Kind = path.hasSuffix(".canvas") ? .canvas : .note
        return VaultItem(url: URL(filePath: "/vault/\(path)"), path: path, kind: kind, children: nil)
    }

    private func search(_ query: String, _ files: [String: String]) throws -> SearchResults {
        try VaultSearch.run(SearchQuery(parsing: query), in: files.map { SearchDocument(item: item($0.key), text: $0.value) })
    }

    private func found(_ query: String) throws -> SearchResult? {
        let results = try search(query, ["Quadro.canvas": Self.board])
        return (results.nameMatches + results.contentMatches).first
    }

    @Test func aWordInATextCardFindsTheCanvas() throws {
        let results = try search("plano", ["Quadro.canvas": Self.board, "Nota.md": "nada aqui"])
        #expect(results.nameMatches.isEmpty)
        let canvas = try #require(results.contentMatches.first)
        #expect(results.contentMatches.map(\.item.path) == ["Quadro.canvas"])
        // Card by card, top to bottom and then left to right.
        #expect(canvas.lines.map(\.card) == ["left", "right", "lower"])
        #expect(canvas.lines.map(\.line) == [0, 0, 1])
        #expect(canvas.lines.map(\.text) == ["Plano A, com [[Bem-vindo]]", "Plano B", "Um plano de #ideia/visual"])
        #expect(canvas.lineCount == 3)
        #expect(canvas.matchCount == 3)
        #expect(Set(canvas.lines.map(\.id)).count == 3)
    }

    @Test func aLineKnowsWhereItsMatchIsInTheCard() throws {
        let line = try #require(try found("visual")?.lines.first)
        #expect(line.card == "lower")
        #expect(line.line == 1)
        #expect(line.range == NSRange(location: 33, length: 6))
        #expect(line.highlights.map { String(line.text[$0]) } == ["visual"])
    }

    @Test func eachCardMatchesOnItsOwn() throws {
        // `A` and `B` are in different cards, so no card holds both.
        #expect(try found("\"Plano A\" \"Plano B\"") == nil)
        #expect(try found("\"Plano A\" OR \"Plano B\"")?.lines.map(\.card) == ["left", "right"])
    }

    @Test func aWordInACardLooksOnlyAtItsText() throws {
        #expect(try found("quadro plano") == nil)
        #expect(try found("file:quadro plano")?.lines.map(\.card) == ["left", "right", "lower"])
        #expect(try found("path:Quadro \"Plano B\"")?.lines.map(\.card) == ["right"])
    }

    @Test func theCanvasNameStillMatches() throws {
        let results = try search("quadro", ["Quadro.canvas": Self.board])
        #expect(results.nameMatches.map(\.item.path) == ["Quadro.canvas"])
        #expect(results.nameMatches.first?.lines.isEmpty == true)
        #expect(results.contentMatches.isEmpty)
    }

    @Test func onlyTextCardsAreSearched() throws {
        for query in ["Orçamento", "example", "\"Fase final\"", "depois", "lower"] {
            #expect(try found(query) == nil, "\(query)")
        }
    }

    @Test func tagsAndUnitsWorkInsideACard() throws {
        #expect(try found("tag:#ideia")?.lines.map(\.card) == ["lower"])
        #expect(try found("line:(segunda plano)") == nil)
        #expect(try found("line:(plano ideia)")?.lines.map(\.card) == ["lower"])
    }

    @Test func aHyphenMatchesTheCardsWithoutTheWord() throws {
        let canvas = try #require(try search("-bem-vindo", ["Quadro.canvas": Self.board]).contentMatches.first)
        #expect(canvas.item.path == "Quadro.canvas")
        #expect(canvas.lines.isEmpty)
    }

    @Test func aCanvasThatDoesNotReadMatchesByNameAlone() throws {
        let broken = ["Quebrado.canvas": "{\"nodes\": [{\"id\": \"a\", \"type\": \"text\", \"text\": \"plano\""]
        #expect(try search("plano", broken).isEmpty)
        #expect(try search("quebrado", broken).nameMatches.map(\.item.path) == ["Quebrado.canvas"])
    }

    @Test func theIndexSearchesTheSampleVaultsCanvases() async throws {
        let index = VaultIndex()
        await index.update(files: try VaultScanner.scan(sampleVault).allFiles)
        let results = try await index.search(SearchQuery(parsing: "nativo"))
        #expect(results.nameMatches.isEmpty)
        let canvas = try #require(results.contentMatches.first { $0.item.kind == .canvas })
        #expect(canvas.item.path == "Projetos/Mapa do app.canvas")
        #expect(canvas.lines.map(\.card) == ["c3d2e4f5a6b7c8d9"])
        #expect(canvas.lines.map(\.text) == ["Um cliente **nativo** para [[Bem-vindo|Obsidian]]."])
    }

    @Test func theIndexReadsAChangedCanvasAgain() async throws {
        let vault = try copyOfSampleVault()
        let files = try VaultScanner.scan(vault).allFiles
        let index = VaultIndex()
        await index.update(files: files)
        let notesRead = await index.readCount

        try Data(Self.board.utf8).write(to: vault.appending(path: "Projetos/Mapa do app.canvas"))

        #expect(await index.update(files: files) == ["Projetos/Mapa do app.canvas"])
        #expect(await index.readCount == notesRead)
        #expect(try await index.search(SearchQuery(parsing: "nativo")).contentMatches.allSatisfy { $0.item.kind != .canvas })
        let canvas = try #require(try await index.search(SearchQuery(parsing: "\"Plano B\"")).contentMatches.first)
        #expect(canvas.item.path == "Projetos/Mapa do app.canvas")
    }
}
