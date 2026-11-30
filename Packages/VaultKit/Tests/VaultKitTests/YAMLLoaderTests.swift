import Foundation
import Testing
import Yams
@testable import VaultKit

@Suite struct YAMLLoaderTests {
    /// Obsidian templates put `{{date}}` in the frontmatter. YAML reads it as a map keyed by another map,
    /// which crashes `Yams.load`.
    @Test func readsTemplatePlaceholdersWithoutCrashing() throws {
        let loaded = try YAMLLoader.load("data: {{date:YYYY-MM-DD}}\ntitulo: Guia\n") as? [String: Any]
        #expect(loaded?["titulo"] as? String == "Guia")
        #expect((loaded?["data"] as? [String: Any])?.isEmpty == true)

        let complexKey = try YAMLLoader.load("? [a, b]\n: c\nd: 1\n") as? [String: Any]
        #expect(complexKey?.keys.sorted() == ["d"])
    }

    @Test func mergesKeysLikeYams() throws {
        let yaml = """
            a: &a {x: 1, y: 1}
            b: &b {x: 2, z: 2}
            one: {<<: *a, y: 9}
            both: {<<: [*a, *b]}
            """
        #expect(BaseValue(yaml: try YAMLLoader.load(yaml)) == BaseValue(yaml: try Yams.load(yaml: yaml)))
        let loaded = try YAMLLoader.load(yaml) as? [String: Any]
        #expect(BaseValue(yaml: loaded?["one"]) == BaseValue(yaml: ["x": 1, "y": 9]))
        #expect(BaseValue(yaml: loaded?["both"]) == BaseValue(yaml: ["x": 1, "y": 1, "z": 2]))
    }

    @Test func readsBasesAndNotesWithTemplateLines() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "template-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let note = folder.appending(path: "Guia.md")
        try Data("---\ndata: {{date:YYYY-MM-DD}}\nvalor: 120\n---\n# Guia\n".utf8).write(to: note)

        let record = BaseRecord.load(VaultItem(url: note, path: "Guia.md", kind: .note, children: nil))
        #expect(record.properties["valor"] == .number(120))
        #expect(record.inexactKeys.contains("data"))

        #expect(try BaseFile.parse("filters: 'valor > 0'\nviews:\n  - type: table\n    name: {{title}}\n").views.count == 1)
    }

    /// Every other note reads exactly as `Yams.load` reads it. Yams reads dates in UTC, so the check runs there.
    @Test func matchesYamsOnTheSampleVault() throws {
        try inZone("UTC") {
            for item in try VaultScanner.scan(sampleVault).allFiles where item.kind == .note {
                let text = try String(contentsOf: item.url, encoding: .utf8)
                guard let frontmatter = Frontmatter.find(in: text) else { continue }
                let yaml = String(text[frontmatter.yamlRange])
                // `Yams.load` crashes on a template's `{{date}}`. The test above checks how YAMLLoader reads one.
                guard !yaml.contains("{{") else { continue }
                #expect(BaseValue(yaml: try YAMLLoader.load(yaml)) == BaseValue(yaml: try Yams.load(yaml: yaml)), "\(item.path)")
            }
        }
    }

    @Test(arguments: testZones) func readsDatesInLocalTime(zone: String) throws {
        try inZone(zone) {
            let loaded = try YAMLLoader.load("dia: 2026-11-30\nhora: 2026-11-30 14:30:00\nzona: 2026-11-30T14:30:00-03:00\ntexto: '2026-11-30'\n") as? [String: Any]
            #expect(loaded?["dia"] as? Date == instant("2026-11-30", in: zone))
            #expect(loaded?["hora"] as? Date == instant("2026-11-30 14:30", in: zone))
            #expect(loaded?["zona"] as? Date == instant("2026-11-30 17:30", in: "UTC"))
            #expect(loaded?["texto"] as? String == "2026-11-30")
        }
    }

    /// A timestamp YAML accepts but a JavaScript date doesn't stays text, instead of a UTC date on another day.
    @Test(arguments: testZones) func keepsTimestampsItCantReadAsText(zone: String) {
        inZone(zone) {
            let record = note("a: 2026-02-30\nb: 2026-11-30T14:30:00.\nc: 2026-11-30 24:00:00\nd: 2026-13-45")
            #expect(evaluate("a.toString()", on: record) == .string("2026-03-02"))
            #expect(PropertyType.inferred(forKey: "a", from: [record.properties["a"]!]) == .date)
            #expect(record.properties["b"] == .string("2026-11-30T14:30:00."))
            #expect(evaluate("c.toString()", on: record) == .string("2026-12-01"))
            #expect(record.properties["d"] == .string("2026-13-45"))
        }
    }
}
