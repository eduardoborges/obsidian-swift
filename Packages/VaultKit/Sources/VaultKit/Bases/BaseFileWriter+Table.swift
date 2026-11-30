import Foundation
import Yams

/// The changes the table makes to its base: a summary the base defines itself.
extension BaseFileWriter {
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
