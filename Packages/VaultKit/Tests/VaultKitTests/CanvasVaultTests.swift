import Foundation
import Testing
@testable import VaultKit

@Suite struct CanvasVaultTests {
    private func item(_ path: String, _ kind: VaultItem.Kind) -> VaultItem {
        VaultItem(url: URL(filePath: "/vault/\(path)"), path: path, kind: kind, children: nil)
    }

    @Test func scansCanvasesAsTheirOwnKind() throws {
        let vault = FileManager.default.temporaryDirectory.appending(path: "CanvasVaultTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: vault, withIntermediateDirectories: true)
        for name in ["Mapa.canvas", "Antigo.CANVAS", "Mapa.canvas.md"] {
            try Data().write(to: vault.appending(path: name))
        }

        let files = try VaultScanner.scan(vault).allFiles
        #expect(files.map(\.path) == ["Antigo.CANVAS", "Mapa.canvas", "Mapa.canvas.md"])
        #expect(files.map(\.kind) == [.canvas, .canvas, .note])
        // Like notes and bases, the name leaves the extension out.
        #expect(files.map(\.name) == ["Antigo", "Mapa", "Mapa.canvas"])
    }

    @Test func linksNeedTheCanvasExtension() {
        let canvas = item("Projetos/Mapa.canvas", .canvas)
        let note = item("Mapa.md", .note)
        let resolver = LinkResolver(tree: [canvas, note])
        #expect(resolver.resolve(WikiLink(target: "Mapa.canvas"))?.path == "Projetos/Mapa.canvas")
        #expect(resolver.resolve(WikiLink(target: "projetos/mapa.CANVAS"))?.path == "Projetos/Mapa.canvas")
        #expect(resolver.resolve(WikiLink(target: "Mapa"))?.path == "Mapa.md")
        #expect(resolver.resolve(WikiLink(target: "Projetos/Mapa")) == nil)
        #expect(resolver.linkTarget(for: canvas) == "Mapa.canvas")
        #expect(resolver.resolve(markdownPath: "Mapa.canvas", from: "Projetos/Nota.md")?.path == "Projetos/Mapa.canvas")
    }

    @Test func searchFindsACanvasByItsFileName() throws {
        let documents = [SearchDocument(item: item("Projetos/Mapa.canvas", .canvas), text: "")]
        for query in ["canvas", "mapa.canvas", "file:Mapa.canvas", "path:Projetos/Mapa.canvas"] {
            let results = try VaultSearch.run(SearchQuery(parsing: query), in: documents)
            #expect(results.nameMatches.map(\.item.path) == ["Projetos/Mapa.canvas"], "\(query)")
        }
    }

    @Test func quickOpenFindsACanvasByNameOrFileName() throws {
        let catalog = QuickOpenCatalog(files: [item("Projetos/Mapa.canvas", .canvas), item("Mapas.md", .note)])
        for query in ["Mapa.canvas", "projetos/mapa.canvas"] {
            let rows = catalog.rows(for: query, recent: [], limit: 10)
            guard case .file(let file) = try #require(rows.first) else {
                Issue.record("“\(query)” found no file")
                continue
            }
            #expect(file.item.path == "Projetos/Mapa.canvas")
            #expect(file.title == "Mapa")
        }
        let rows = catalog.rows(for: "Mapa", recent: [], limit: 10)
        #expect(rows.count == 2)
    }
}
