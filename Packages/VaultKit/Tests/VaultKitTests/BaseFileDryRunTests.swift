import Foundation
import Testing
import Yams
@testable import VaultKit

/// A copy of a real vault to read the `.base` files from: `VAULTKIT_REAL_VAULT`, or the copy the app's
/// container keeps on the developer's Mac. Nothing is ever written to it.
private let realVault: URL? = {
    if let path = ProcessInfo.processInfo.environment["VAULTKIT_REAL_VAULT"] { return URL(filePath: path) }
    let copy = FileManager.default.homeDirectoryForCurrentUser
        .appending(path: "Library/Containers/dev.obsidianswift.app/Data/Notas-copia")
    return FileManager.default.fileExists(atPath: copy.path) ? copy : nil
}()

/// Runs every kind of change over every real base, in memory, and checks that each change touches only
/// the lines it needs and that the base reads back with only that setting different.
@Suite struct BaseFileDryRunTests {
    @Test(.enabled(if: realVault != nil, "Needs a copy of a real vault"))
    func changesOnlyTheLinesEachChangeNeeds() throws {
        let files = try FileManager.default.subpathsOfDirectory(atPath: realVault!.path)
            .filter { $0.hasSuffix(".base") }
            .sorted()
        #expect(!files.isEmpty)
        var changes = 0
        for path in files {
            let text = try String(contentsOf: realVault!.appending(path: path), encoding: .utf8)
            var run = DryRun(path: path, text: text, base: try BaseFile.parse(text))
            try run.summaries()
            try run.formulas()
            try run.displayNames()
            try run.columns()
            try run.removingFormulas()
            changes += run.changes
        }
        print("dry run: \(files.count) bases, \(changes) changes")
    }
}

private struct DryRun {
    let path: String
    let text: String
    let base: BaseFile
    var changes = 0

    mutating func summaries() throws {
        for (index, view) in base.views.enumerated() {
            for (column, name) in view.summaries {
                try unchanged("keep summary \(column)") { root throws(BaseError) in try SummaryChange(name, column: column, view: index, in: root) }
                let other = name == "Unique" ? "Filled" : "Unique"
                try check("summary \(column) in view \(index)", removed: 1, inserted: 1) { root throws(BaseError) in
                    try SummaryChange(other, column: column, view: index, in: root)
                } then: { $0.views[index].summaries[column] = other }
                try check("remove summary \(column) in view \(index)", removed: view.summaries.count == 1 ? 2 : 1, inserted: 0) { root throws(BaseError) in
                    try SummaryChange(nil, column: column, view: index, in: root)
                } then: { $0.views[index].summaries[column] = nil }
            }
            if let column = view.order.first(where: { view.summaries[$0] == nil }) {
                try check("new summary \(column) in view \(index)", removed: 0, inserted: view.summaries.isEmpty ? 2 : 1) { root throws(BaseError) in
                    try SummaryChange("Filled", column: column, view: index, in: root)
                } then: { $0.views[index].summaries[column] = "Filled" }
            }
        }
    }

    mutating func formulas() throws {
        for (name, expression) in base.formulas {
            try unchanged("keep formula \(name)") { root throws(BaseError) in try FormulaChange(name, expression: expression, in: root) }
            let changed = "(" + expression + ")"
            try check("formula \(name)", removed: 1, inserted: 1) { root throws(BaseError) in
                try FormulaChange(name, expression: changed, in: root)
            } then: { $0.formulas[name] = changed }
        }
        // The longest formula has the regexes, quotes and html() a new one is likely to have too.
        let copied = base.formulas.values.max { $0.count < $1.count } ?? #"if(valor < 0, "-", "") + "R$ ""#
        try check("new formula", removed: 0, inserted: base.formulas.isEmpty ? 2 : 1) { root throws(BaseError) in
            try FormulaChange("copia", expression: copied, in: root)
        } then: { $0.formulas["copia"] = copied }
    }

    mutating func displayNames() throws {
        for (column, name) in base.displayNames {
            try unchanged("keep name of \(column)") { root throws(BaseError) in try DisplayNameChange(name, column: column, in: root) }
            try check("name of \(column)", removed: 1, inserted: 1) { root throws(BaseError) in
                try DisplayNameChange(name + " 📅", column: column, in: root)
            } then: { $0.displayNames[column] = name + " 📅" }
            let key = column.split(separator: ".").last.map(String.init) ?? column
            try check("remove name of \(column)", inserted: 0, removing: { $0.contains(key) || $0.contains("displayName:") || $0.hasPrefix("properties:") }) { root throws(BaseError) in
                try DisplayNameChange(nil, column: column, in: root)
            } then: { $0.displayNames[column] = nil }
        }
        try check("name of a new column", removed: 0, inserted: base.displayNames.isEmpty ? 3 : 2) { root throws(BaseError) in
            try DisplayNameChange("Nova: coluna", column: "formula.nova", in: root)
        } then: { $0.displayNames["formula.nova"] = "Nova: coluna" }
    }

    mutating func columns() throws {
        for (index, view) in base.views.enumerated() {
            if let column = view.order.first {
                try unchanged("keep column \(column)") { root throws(BaseError) in try ColumnChange(column, view: index, in: root) }
            }
            // A flow list changes on its own line instead of getting a new one.
            try check("new column in view \(index)", inserted: view.order.isEmpty ? 3 : 1, removing: { $0.contains("order: [") }) { root throws(BaseError) in
                try ColumnChange("formula.nova", view: index, in: root)
            } then: { base in
                if base.views[index].order.isEmpty { base.views[index].order = ["file.name"] }
                base.views[index].order.append("formula.nova")
            }
        }
    }

    mutating func removingFormulas() throws {
        try unchanged("remove a formula that isn't there") { root throws(BaseError) in RemoveFormulaChange("inexistente", in: root) }
        for name in base.formulas.keys {
            let column = "formula." + name
            let emptyKeys = ["formulas:", "properties:", "order:", "summaries:", "sort:", "groupBy:"]
            func namesIt(_ line: Substring) -> Bool {
                let content = line.drop { $0 == " " }
                return content.hasPrefix(name + ":") || content.contains(column + ":") || content.hasSuffix(" " + column)
                    || content.contains("displayName:") || content.contains("direction:") || emptyKeys.contains(String(content))
            }
            try check("remove formula \(name)", removing: namesIt, inserting: { $0.contains("order: [") }) { root throws(BaseError) in
                RemoveFormulaChange(name, in: root)
            } then: { base in
                base.formulas[name] = nil
                base.displayNames[column] = nil
                for index in base.views.indices {
                    base.views[index].order.removeAll { $0 == column }
                    base.views[index].summaries[column] = nil
                    base.views[index].sort.removeAll { $0.property == column }
                    if base.views[index].groupBy?.property == column { base.views[index].groupBy = nil }
                }
            }
        }
    }

    /// Writes the change in memory and checks how many lines it removed and added, that each of them is one
    /// the change could touch, and that the base reads back as `update` says.
    private mutating func check<Change: BaseChange>(
        _ what: String, removed: Int? = nil, inserted: Int? = nil,
        removing isExpectedRemoval: (Substring) -> Bool = { _ in true },
        inserting isExpectedInsertion: (Substring) -> Bool = { _ in true },
        _ change: (Node.Mapping) throws(BaseError) -> Change,
        then update: (inout BaseFile) -> Void
    ) throws {
        let comment: Comment = "\(path): \(what)"
        let written = try BaseFileWriter.write(text, change)
        #expect(!written.rewritten, comment)

        let lines = Self.lines(of: text)
        var removedLines: [Substring] = []
        var insertedLines: [Substring] = []
        for difference in Self.lines(of: written.text).difference(from: lines) {
            switch difference {
            case .remove(_, let line, _): removedLines.append(line)
            case .insert(_, let line, _): insertedLines.append(line)
            }
        }
        if let removed { #expect(removedLines.count == removed, comment) }
        if let inserted { #expect(insertedLines.count == inserted, comment) }
        let removalsFit = removedLines.allSatisfy(isExpectedRemoval)
        let insertionsFit = insertedLines.allSatisfy(isExpectedInsertion)
        #expect(removalsFit, "\(comment): \(removedLines)")
        #expect(insertionsFit, "\(comment): \(insertedLines)")

        var expected = base
        update(&expected)
        #expect(try BaseFile.parse(written.text) == expected, comment)
        changes += 1
    }

    private mutating func unchanged<Change: BaseChange>(_ what: String, _ change: (Node.Mapping) throws(BaseError) -> Change) throws {
        let written = try BaseFileWriter.write(text, change)
        #expect(written.text == text, "\(path): \(what)")
        changes += 1
    }

    private static func lines(of text: String) -> [Substring] {
        text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
    }
}
