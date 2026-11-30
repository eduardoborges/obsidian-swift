import Foundation
import Testing
@testable import VaultKit

/// Every entry in the catalog has to be something `RowEvaluation` runs, or the editor would suggest a
/// formula that fails.
@Suite struct FormulaCatalogTests {
    let catalog = FormulaCatalog.standard

    func row() throws -> RowEvaluation {
        let tree = try VaultScanner.scan(sampleVault)
        let base = try BaseFile.parse(try String(contentsOf: sampleVault.appending(path: "Leituras.base"), encoding: .utf8))
        let query = BaseQuery(base: base, basePath: "Leituras.base", records: tree.allFiles.map(BaseRecord.load), resolver: LinkResolver(tree: tree))
        return RowEvaluation(query: query, record: try #require(query.records.first { $0.item.name == "Duna" }))
    }

    func isUnknown(_ value: BaseValue) -> Bool {
        if case .error(let message) = value { message.hasPrefix("Unknown") } else { false }
    }

    @Test func runsEveryFunction() throws {
        let row = try row()
        for entry in catalog.functions {
            #expect(!isUnknown(row.evaluate(entry.name + "()")), "\(entry.name)")
            #expect(entry.receivers.isEmpty && !entry.isField, "\(entry.name)")
        }
    }

    @Test func runsEveryMethodAndField() throws {
        let row = try row()
        let samples: [FormulaCatalog.Entry.Receiver: String] = [
            .any: "'a'", .string: "'a'", .number: "1.5", .list: "[1, 2]", .date: "date('2026-11-30')",
            .file: "file", .link: "link('Duna')", .object: "note", .regex: "/a/",
        ]
        for entry in catalog.members + catalog.fileFields {
            #expect(!entry.receivers.isEmpty, "\(entry.name)")
            for receiver in entry.receivers {
                let source = samples[receiver]! + "." + entry.name + (entry.isField ? "" : "()")
                let value = row.evaluate(source)
                #expect(!isUnknown(value), "\(source)")
                // A field the evaluator doesn't know reads as nothing rather than as an error.
                if entry.isField { #expect(value != .null, "\(source)") }
            }
        }
    }

    @Test func namesEachEntryOnce() {
        for entries in [catalog.functions, catalog.members, catalog.fileFields] {
            #expect(Set(entries.map(\.name)).count == entries.count)
        }
    }

    @Test func insertsCallsOpenUnlessTheyTakeNothing() throws {
        let today = try #require(catalog.functions.first { $0.name == "today" })
        let round = try #require(catalog.members.first { $0.name == "round" })
        let length = try #require(catalog.members.first { $0.name == "length" })
        #expect(today.insertion == "today()")
        #expect(round.insertion == "round(")
        #expect(length.insertion == "length")
    }
}
