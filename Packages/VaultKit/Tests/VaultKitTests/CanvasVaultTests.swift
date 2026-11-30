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

    @Test func readsTheSampleVaultsCanvas() throws {
        let tree = try VaultScanner.scan(sampleVault)
        let item = try #require(tree.item(atPath: "Projetos/Mapa do app.canvas"))
        #expect(item.kind == .canvas)
        #expect(item.name == "Mapa do app")

        let snapshot = try CanvasStore.load(item.url)
        let canvas = snapshot.canvas
        #expect(canvas.problems.isEmpty)
        #expect(canvas.text == (try String(contentsOf: item.url, encoding: .utf8)))
        #expect(canvas.nodes.map(\.type) == ["group", "group", "text", "file", "file", "link", "file", "text", "file", "text"])
        #expect(Set(canvas.nodes.compactMap(\.color?.preset)) == Set(CanvasColor.Preset.allCases))
        #expect(canvas.nodes.contains { $0.color?.rgb != nil })
        #expect(Set(canvas.edges.flatMap { [$0.from.side, $0.to.side] }) == Set(CanvasSide.allCases))

        // Every file card points at a file in the vault.
        for node in canvas.nodes {
            if case .file(let path, _) = node.content {
                #expect(tree.item(atPath: path) != nil, "\(path)")
            }
        }
        let groups = canvas.nodes.map { canvas.group(containing: $0).flatMap { group in
            if case .group(let label, _, _) = group.content { label } else { nil }
        } }
        #expect(groups == [nil, nil, "Fase 1", "Fase 1", "Fase 1", "Referências", "Referências", nil, nil, nil])
    }

    /// The second sample canvas holds what the first leaves out: PDF, base, GIF and missing file cards, a block
    /// subpath, a node of a type the app doesn't know, cover and repeat backgrounds, and edges without sides.
    @Test func readsTheSampleVaultsSecondCanvas() throws {
        let tree = try VaultScanner.scan(sampleVault)
        let item = try #require(tree.item(atPath: "Projetos/Painel de anexos.canvas"))
        let canvas = try CanvasStore.load(item.url).canvas
        #expect(canvas.text == (try String(contentsOf: item.url, encoding: .utf8)))
        #expect(canvas.nodes.map(\.type) == ["group", "group", "group", "file", "file", "file", "file", "file", "text", "sticker", "link"])
        #expect(canvas.problems == [
            .unknownNodeType(node: "d09fab10ced2e3f9", type: "sticker"),
            .missingNode(edge: "c5e4fa65b3c7d84e", node: "0000000000000000"),
        ])
        #expect(canvas.canBeSaved)

        let styles = canvas.nodes.compactMap { node -> CanvasBackgroundStyle? in
            if case .group(_, _, let style) = node.content { style } else { nil }
        }
        #expect(styles == [.cover, .repeat])
        #expect(canvas.edges.contains { $0.from.side == nil && $0.to.side == nil })
        #expect(canvas.edges.contains { $0.from.shape == .arrow && $0.to.shape == .arrow })
        #expect(canvas.edges.contains { $0.to.shape == .none })

        let missing = canvas.nodes.compactMap { node -> String? in
            guard case .file(let path, _) = node.content, tree.item(atPath: path) == nil else { return nil }
            return path
        }
        #expect(missing == ["Anexos/sumiu.png"])
        // Every card sits in a group.
        #expect(canvas.nodes.filter { !$0.isGroup }.allSatisfy { canvas.group(containing: $0) != nil })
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
