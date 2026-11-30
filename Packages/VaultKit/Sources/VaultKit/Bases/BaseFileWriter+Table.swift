import Foundation
import Yams

/// The changes the table makes to its base: a column's width and a summary the base defines itself.
extension BaseFileWriter {
    /// Sets the width of a column in view `index`, in points, under the view's `columnSize`, or goes back to the
    /// automatic width for `nil`. Obsidian finds a note property there only as `note.name`, so a new key is
    /// written that way, and a key the file already has for the column keeps its spelling.
    public static func settingColumnWidth(_ width: Int?, forColumn key: String, inView index: Int, of original: String) throws(BaseError) -> String {
        let path: YAMLPath = ["views", .index(index), "columnSize"]
        let root = try tree(of: original)
        let sizes = try root.view(index)["columnSize"]?.mapping
        let column = BaseFile.columnKey(key)
        let existing = sizes?.keys.compactMap(\.string).first { BaseFile.columnKey($0) == column }
        guard let width else {
            guard let existing else { return original }
            // The last width takes `columnSize` along, rather than leaving it empty.
            let removed = sizes?.count == 1 ? path : path + [.key(existing)]
            return try write(original) { _ throws(BaseError) in RemoveKeyChange(path: removed) }.text
        }
        guard width > 0 else { throw .invalidFile("A column's width has to be above 0.") }
        let spelled = existing ?? (column.hasPrefix("file.") || column.hasPrefix("formula.") ? column : "note." + column)
        return try write(original) { root throws(BaseError) in SetChange(path + [.key(spelled)], to: .integer(width), in: root) }.text
    }

    /// Defines the summary `name` in the base's own `summaries` as `formula`, which works on the column's `values`,
    /// and shows it under `key` in view `index`. A summary of that name already there gets the new formula.
    public static func addingSummary(
        _ name: String, formula: String, forColumn key: String, inView index: Int, of original: String
    ) throws(BaseError) -> String {
        let name = name.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { throw .invalidFile("A summary needs a name.") }
        let defined = try write(original) { root throws(BaseError) in
            try FormulaChange(name, expression: formula, section: "summaries", in: root)
        }.text
        return try settingSummary(name, forColumn: key, inView: index, of: defined)
    }
}

extension BaseQuery {
    /// What `formula` gives as a summary of `values`, a column's values, before it's saved. Its one value is `.null`
    /// while the formula is empty, and its problem says why the formula doesn't parse.
    public func summaryPreview(_ formula: String, of values: [BaseValue]) -> FormulaPreview {
        // Run as saving writes it, on one line.
        let source = BaseFormulaEdit.oneLine(formula)
        guard !source.isEmpty else { return FormulaPreview(problem: nil, values: [.null]) }
        if let problem = FormulaPreview.problem(in: source) {
            return FormulaPreview(problem: problem, values: [])
        }
        let value = RowEvaluation(query: self, record: nil).evaluate(source, locals: ["values": .list(values)])
        return FormulaPreview(problem: nil, values: [value])
    }
}
