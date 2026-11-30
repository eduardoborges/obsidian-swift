#if DEBUG
import AppKit
import VaultKit

/// Steps for the table of the open base (or the embed `bembed=` picked), which go through the same `BaseDocument`
/// methods as the table's menus.
///
/// - `sumadd=KEY/NAME/FORMULA` runs Add Summary on column `KEY`, prints its preview and saves it. The formula
///   can hold `/` but not `|`.
/// - `bwidth=KEY:WIDTH` gives a column a width, as dragging its header's edge does, and `bwidth=KEY:` gives it its own
///   width back. It prints the view's widths.
/// - `bdrop=KEY>TARGET` drops the header of `KEY` on the header of `TARGET`, and prints the columns.
extension EditorDriver {
    static let baseTableSteps: Set = ["sumadd", "bwidth", "bdrop"]

    static func driveBaseTable(_ command: String, _ argument: String) async -> Bool {
        guard let document = baseTarget ?? vault?.openBase else {
            print("drive=error no base")
            return false
        }
        for _ in 0..<50 where document.table == nil {
            try? await Task.sleep(for: .milliseconds(100))
        }
        switch command {
        case "sumadd":
            let parts = argument.split(separator: "/", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 3 else { return unknownTableStep(command, argument) }
            document.openSummaryEditor(for: parts[0])
            document.summaryDrafts[parts[0]] = BaseDocument.SummaryDraft(name: parts[1], formula: parts[2])
            if let draft = document.summaryDrafts[parts[0]], let preview = document.summaryPreview(of: draft, column: parts[0]) {
                print("drive=sumadd problem=\(preview.problem ?? "none") value=\(preview.values.map(\.text))")
            }
            document.saveSummary()
            let summaries = document.table?.summaries.compactMap { $0.map { "\($0.name)=\($0.value.text)" } } ?? []
            print("drive=sumadd editor=\(document.summaryEditor ?? "closed") summaries=\(summaries)")
        case "bwidth":
            let parts = argument.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 2 else { return unknownTableStep(command, argument) }
            document.setColumnWidth(Int(parts[1]), forColumn: parts[0])
            let widths = document.table?.columns.map { "\($0.key)=\(document.columnWidth(of: $0.key).map(String.init) ?? "auto")" } ?? []
            print("drive=bwidth \(widths)")
        case "bdrop":
            let keys = argument.split(separator: ">").map(String.init)
            guard keys.count == 2 else { return unknownTableStep(command, argument) }
            let moved = document.moveColumn(keys[0], onto: keys[1])
            print("drive=bdrop moved=\(moved) columns=\(document.table?.columns.map(\.key) ?? [])")
        default:
            return false
        }
        if let error = document.editError { print("drive=edit-error \(error)") }
        return true
    }

    private static func unknownTableStep(_ command: String, _ argument: String) -> Bool {
        print("drive=error unknown step: \(command)=\(argument)")
        return false
    }
}
#endif
