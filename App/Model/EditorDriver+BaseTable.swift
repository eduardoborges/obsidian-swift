#if DEBUG
import AppKit
import VaultKit

/// Steps for the table of the open base (or the embed `bembed=` picked), which go through the same `BaseDocument`
/// methods as the table's menus.
///
/// - `sumadd=KEY/NAME/FORMULA` runs Add Summary on column `KEY`, prints its preview and saves it. The formula
///   can hold `/` but not `|`.
extension EditorDriver {
    static let baseTableSteps: Set = ["sumadd"]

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
