import Foundation
import Testing
@testable import VaultKit

@Suite struct TagTreeTests {
    /// Each node as `label count`, indented two spaces a level.
    private func lines(_ nodes: [TagNode], depth: Int = 0) -> [String] {
        nodes.flatMap { node in
            [String(repeating: "  ", count: depth) + "\(node.label) \(node.noteCount)"] + lines(node.children ?? [], depth: depth + 1)
        }
    }

    private let notes = [
        ["ideia/visual", "projeto"],
        ["ideia", "Projeto"],
        ["ideia/visual/cor"],
        ["leitura"],
    ]

    @Test func nestsTagsAndCountsEachNoteOnce() {
        let nodes = TagTree.nodes(from: notes, nested: true, order: .name)
        #expect(lines(nodes) == [
            "ideia 3",
            "  visual 2",
            "    cor 1",
            "leitura 1",
            // One note each, so the spelling that sorts first wins.
            "Projeto 2",
        ])
        #expect(nodes[0].children?.first?.tag == "ideia/visual")
        #expect(nodes[1].children == nil)
    }

    @Test func sortsByFrequency() {
        #expect(lines(TagTree.nodes(from: notes, nested: true, order: .frequency)).first == "ideia 3")
        #expect(lines(TagTree.nodes(from: notes, nested: true, order: .frequency)).last == "leitura 1")
        #expect(TagTree.nodes(from: notes, nested: true, order: .frequency).map(\.label) == ["ideia", "Projeto", "leitura"])
    }

    @Test func listsWrittenTagsWhenFlat() {
        let nodes = TagTree.nodes(from: notes, nested: false, order: .name)
        #expect(lines(nodes) == ["ideia 3", "ideia/visual 2", "ideia/visual/cor 1", "leitura 1", "Projeto 2"])
    }

    @Test func showsTheSpellingMostNotesUse() {
        let nodes = TagTree.nodes(from: [["Projeto"], ["projeto"], ["projeto"]], nested: true, order: .name)
        #expect(nodes.map(\.tag) == ["projeto"])
        #expect(nodes.first?.searchQuery == "tag:#projeto")
    }

    @Test func countsMatchWhatTheSearchFinds() async throws {
        let tree = try VaultScanner.scan(sampleVault)
        let index = VaultIndex()
        await index.update(files: tree.allFiles)
        let nodes = await index.tagNodes(nested: true, order: .name)
        #expect(!nodes.isEmpty)

        func check(_ nodes: [TagNode]) async throws {
            for node in nodes {
                let results = try await index.search(SearchQuery(parsing: node.searchQuery))
                #expect(results.contentMatches.count + results.nameMatches.count == node.noteCount, "\(node.tag)")
                try await check(node.children ?? [])
            }
        }
        try await check(nodes)
    }
}

@Suite struct PropertyUsageTests {
    private func record(_ path: String, _ frontmatter: String) -> BaseRecord {
        let item = VaultItem(url: URL(filePath: "/v/" + path), path: path, kind: .note)
        return BaseRecord.read(item, text: "---\n\(frontmatter)\n---\nBody\n", size: 0, created: nil, modified: nil).record
    }

    @Test func countsNotesAndTakesTypes() {
        let records = [
            record("A.md", "status: draft\ntags: [x]\nnota: 3"),
            record("B.md", "Status: done\nnota: 5\ndata: 2026-11-30"),
            record("C.md", "status: done\nlista: [a, b]"),
        ]
        let usage = PropertyUsage.list(in: records, declared: ["lista": .tags], order: .frequency)
        #expect(usage.map(\.name) == ["status", "nota", "data", "lista", "tags"])
        #expect(usage.map(\.noteCount) == [3, 2, 1, 1, 1])
        #expect(usage.map(\.type) == [.text, .number, .date, .tags, .tags])

        let byName = PropertyUsage.list(in: records, declared: [:], order: .name)
        #expect(byName.map(\.name) == ["data", "lista", "nota", "status", "tags"])
        #expect(byName[1].type == .list)
    }

    @Test func quotesNamesTheSearchWouldSplit() {
        let records = [record("A.md", "\"prazo: final\": 1\nmeu campo: 2")]
        let queries = PropertyUsage.list(in: records, declared: [:], order: .name).map(\.searchQuery)
        #expect(queries == ["[meu campo]", "[\"prazo: final\"]"])
        #expect(queries.map(SearchQuery.init(parsing:)) == [.property("meu campo", value: nil), .property("prazo: final", value: nil)])
    }

    @Test func countsMatchWhatTheSearchFinds() async throws {
        let tree = try VaultScanner.scan(sampleVault)
        let index = VaultIndex()
        await index.update(files: tree.allFiles)
        let usage = await index.propertyUsage(declared: PropertyType.declared(inVault: sampleVault), order: .name)
        #expect(usage.count > 3)
        for property in usage {
            let results = try await index.search(SearchQuery(parsing: property.searchQuery))
            #expect(results.contentMatches.count + results.nameMatches.count == property.noteCount, "\(property.name)")
        }
    }
}
