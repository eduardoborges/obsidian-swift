import Foundation
import Testing
import Yams
@testable import VaultKit

/// A copy of a real vault to read the `.base` files from: `VAULTKIT_REAL_VAULT`, or the copy the app's
/// container keeps on the developer's Mac. Nothing is ever written to it.
let realVault: URL? = {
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
            try run.toolbar()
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
        let lines = Self.lines(of: text)
        func sitsUnder(_ key: String, _ index: Int) -> Bool { Self.parent(of: index, in: lines).map { Self.content(lines[$0]) == key } == true }
        for (column, name) in base.displayNames {
            try unchanged("keep name of \(column)") { root throws(BaseError) in try DisplayNameChange(name, column: column, in: root) }
            try check("name of \(column)", removed: 1, inserted: 1) { root throws(BaseError) in
                try DisplayNameChange(name + " 📅", column: column, in: root)
            } then: { $0.displayNames[column] = name + " 📅" }
            func namesIt(_ index: Int) -> Bool {
                let content = Self.content(lines[index])
                return (content.hasPrefix(column + ":") || content.hasPrefix("note." + column + ":")) && sitsUnder("properties:", index)
            }
            try check("remove name of \(column)", inserted: 0, removingSettingsOf: namesIt) { root throws(BaseError) in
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
        let lines = Self.lines(of: text)
        for name in base.formulas.keys {
            let column = "formula." + name
            // The formula's own line under `formulas`, or any line that names its column.
            func namesIt(_ index: Int) -> Bool {
                let isFormula = Self.content(lines[index]).hasPrefix(name + ":")
                    && Self.parent(of: index, in: lines).map { Self.content(lines[$0]) == "formulas:" } == true
                return isFormula || Self.mentions(column, in: lines[index])
            }
            try check("remove formula \(name)", removingSettingsOf: namesIt, inserting: { $0.contains("order: [") }) { root throws(BaseError) in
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

    /// The toolbar's changes: views, sorting, grouping, columns and the limit.
    mutating func toolbar() throws {
        let yaml = try YAMLLines(text)
        guard case .sequence(let items)? = yaml.root["views"]?.value else { return }
        for (index, view) in base.views.enumerated() {
            let viewPath: YAMLPath = ["views", .index(index)]
            try check("rename view \(index)", removed: 1, inserted: 1) { root throws(BaseError) in
                SetChange(viewPath + ["name"], to: .text(view.name + " 2"), in: root)
            } then: { $0.views[index].name = view.name + " 2" }
            try check("type of view \(index)", removed: 1, inserted: 1) { root throws(BaseError) in
                SetChange(viewPath + ["type"], to: .text("cards"), in: root)
            } then: { $0.views[index].type = "cards" }
            try check("limit of view \(index)", removed: view.limit == nil ? 0 : 1, inserted: 1) { root throws(BaseError) in
                SetChange(viewPath + ["limit"], to: .integer(7), in: root)
            } then: { $0.views[index].limit = 7 }
            try check("sort view \(index)", removed: 0, inserted: view.sort.isEmpty ? 3 : 2) { _ throws(BaseError) in
                InsertItemChange(path: viewPath + ["sort"], index: nil, value: .mapping([("property", .text("file.name")), ("direction", .text("DESC"))]))
            } then: { $0.views[index].sort.append(.init(property: "file.name", ascending: false)) }
            if let groupBy = view.groupBy {
                try check("group direction in view \(index)", removed: 1, inserted: 1) { root throws(BaseError) in
                    SetChange(viewPath + ["groupBy", "direction"], to: .text(groupBy.ascending ? "DESC" : "ASC"), in: root)
                } then: { $0.views[index].groupBy?.ascending.toggle() }
                try check("ungroup view \(index)", removed: 3, inserted: 0) { _ throws(BaseError) in
                    RemoveKeyChange(path: viewPath + ["groupBy"])
                } then: { $0.views[index].groupBy = nil }
            } else {
                try check("group view \(index)", removed: 0, inserted: 3) { root throws(BaseError) in
                    SetChange(viewPath + ["groupBy"], to: .mapping([("property", .text("file.folder")), ("direction", .text("ASC"))]), in: root)
                } then: { $0.views[index].groupBy = .init(property: "file.folder", ascending: true) }
            }
            if view.order.count > 1 {
                try check("move a column in view \(index)", removed: 1, inserted: 1) { _ throws(BaseError) in
                    MoveItemChange(path: viewPath + ["order"], source: view.order.count - 1, destination: 0)
                } then: { $0.views[index].order.insert($0.views[index].order.removeLast(), at: 0) }
                try check("hide a column in view \(index)", removed: 1, inserted: 0) { _ throws(BaseError) in
                    RemoveItemChange(path: viewPath + ["order"], index: 0, whenEmpty: .removeKey)
                } then: { $0.views[index].order.removeFirst() }
            }
            let viewLines = items.items[index].lastLine - items.items[index].line + 1
            try check("duplicate view \(index)", removed: 0, inserted: viewLines) { _ throws(BaseError) in
                try DuplicateViewChange(index, named: "Cópia")
            } then: { base in
                var copy = base.views[index]
                copy.name = "Cópia"
                base.views.insert(copy, at: index + 1)
            }
            try check("remove view \(index)", removed: viewLines, inserted: 0) { _ throws(BaseError) in
                RemoveItemChange(path: ["views"], index: index, whenEmpty: .keepEmptyList)
            } then: { $0.views.remove(at: index) }
            if index > 0 {
                // The line diff may find it shorter to move the views above down, so only the meaning is checked.
                try check("move view \(index) to the top") { _ throws(BaseError) in
                    MoveItemChange(path: ["views"], source: index, destination: 0)
                } then: { $0.views.insert($0.views.remove(at: index), at: 0) }
            }
        }
        try check("new view", removed: 0, inserted: 2) { _ throws(BaseError) in
            InsertItemChange(path: ["views"], index: nil, value: .mapping([("type", .text("table")), ("name", .text("Nova"))]))
        } then: { $0.views.append(.init(type: "table", name: "Nova", filters: nil, order: [], limit: nil, summaries: [:])) }
    }

    /// Writes the change in memory and checks how many lines it removed and added, that each of them is one
    /// the change could touch, and that the base reads back as `update` says. With `removingSettingsOf`,
    /// which picks out by number the lines that name a column, every removed line has to be a setting of
    /// that column (see `fits`).
    private mutating func check<Change: BaseChange>(
        _ what: String, removed: Int? = nil, inserted: Int? = nil,
        removing isExpectedRemoval: (Substring) -> Bool = { _ in true },
        removingSettingsOf names: ((Int) -> Bool)? = nil,
        inserting isExpectedInsertion: (Substring) -> Bool = { _ in true },
        _ change: (Node.Mapping) throws(BaseError) -> Change,
        then update: (inout BaseFile) -> Void
    ) throws {
        let comment: Comment = "\(path): \(what)"
        let written = try BaseFileWriter.write(text, change)
        #expect(!written.rewritten, comment)

        let lines = Self.lines(of: text)
        var removedOffsets: [Int] = []
        var removedLines: [Substring] = []
        var insertedLines: [Substring] = []
        for difference in Self.lines(of: written.text).difference(from: lines) {
            switch difference {
            case .remove(let offset, let line, _):
                removedOffsets.append(offset)
                removedLines.append(line)
            case .insert(_, let line, _):
                insertedLines.append(line)
            }
        }
        if let names {
            let fit = Self.runs(removedOffsets).allSatisfy { run in
                Self.blocks(run, in: lines).allSatisfy { Self.fits($0, under: Self.parent(of: $0[0], in: lines), in: lines, names: names) }
            }
            #expect(fit, "\(comment): \(removedLines)")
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

    // MARK: Removed settings

    /// Whether a removed block holds only settings of one column, as `names` picks out the lines that name
    /// it. A block fits when its first line names the column, when it's a `displayName` under a key that
    /// does, when it's a key like `groupBy:` whose `property:` is the column, or when it's a key whose own
    /// blocks all fit, the way `summaries:` goes with its last entry.
    static func fits(_ block: [Int], under parent: Int?, in lines: [Substring], names: (Int) -> Bool) -> Bool {
        let head = content(lines[block[0]])
        if names(block[0]) { return true }
        if head.hasPrefix("displayName:"), let parent, names(parent) { return true }
        let children = Array(block.dropFirst())
        guard head.hasSuffix(":"), !children.isEmpty else { return false }
        if children.contains(where: { content(lines[$0]).hasPrefix("property:") && names($0) }) { return true }
        return blocks(children, in: lines).allSatisfy { fits($0, under: block[0], in: lines, names: names) }
    }

    /// Offsets split where they stop being consecutive.
    static func runs(_ offsets: [Int]) -> [[Int]] {
        var runs: [[Int]] = []
        for offset in offsets.sorted() {
            if let last = runs.last?.last, last + 1 == offset {
                runs[runs.count - 1].append(offset)
            } else {
                runs.append([offset])
            }
        }
        return runs
    }

    /// Lines split into blocks: a line, then the lines under it, which are indented further or are the
    /// items of a list at its key's column.
    static func blocks(_ indexes: [Int], in lines: [Substring]) -> [[Int]] {
        var blocks: [[Int]] = []
        for index in indexes where !lines[index].allSatisfy(\.isWhitespace) {
            if let head = blocks.last?.first, isUnder(lines[index], lines[head]) {
                blocks[blocks.count - 1].append(index)
            } else {
                blocks.append([index])
            }
        }
        return blocks
    }

    private static func isUnder(_ line: Substring, _ head: Substring) -> Bool {
        indent(line) > indent(head) || (indent(line) == indent(head) && content(line).hasPrefix("- ") && !content(head).hasPrefix("- "))
    }

    /// The nearest line above with less indent, which holds the key the line sits under.
    static func parent(of index: Int, in lines: [Substring]) -> Int? {
        lines.indices[..<index].last { line in
            !lines[line].allSatisfy(\.isWhitespace) && !content(lines[line]).hasPrefix("#") && indent(lines[line]) < indent(lines[index])
        }
    }

    /// Whether `line` has `word` with no letter, digit, `_` or `.` right before or after it, so
    /// `formula.brl` isn't found in `formula.brl_pago`.
    static func mentions(_ word: String, in line: Substring) -> Bool {
        func joins(_ character: Character?) -> Bool {
            character.map { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "." } ?? false
        }
        var start = line.startIndex
        while let range = line[start...].range(of: word) {
            let before = range.lowerBound > line.startIndex ? line[line.index(before: range.lowerBound)] : nil
            let after = range.upperBound < line.endIndex ? line[range.upperBound] : nil
            if !joins(before), !joins(after) { return true }
            start = line.index(after: range.lowerBound)
        }
        return false
    }

    static func content(_ line: Substring) -> Substring {
        line.drop { $0 == " " }
    }

    private static func indent(_ line: Substring) -> Int {
        line.prefix { $0 == " " }.count
    }
}
