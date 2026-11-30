import SwiftUI
import VaultKit

/// The Base menu, for the base open in the window.
struct BaseCommands: Commands {
    let vault: VaultModel

    var body: some Commands {
        CommandMenu("Base") {
            Button("New Formula…") { vault.openBase?.openFormulaEditor(.new) }
                .keyboardShortcut("n", modifiers: [.command, .option])
                .disabled(vault.openBase?.canEditFormulas != true)
            Menu("Edit Formula") {
                ForEach(formulaColumns) { column in
                    Button("\(column.title)…") {
                        vault.openBase?.openFormulaEditor(.formula(String(column.key.dropFirst("formula.".count))))
                    }
                }
            }
            .disabled(formulaColumns.isEmpty)
        }
    }

    /// The formula columns of the view on screen. The editor opens from a column's header, so a formula
    /// the view doesn't show isn't listed.
    private var formulaColumns: [BaseTable.Column] {
        guard let document = vault.openBase, document.canEditFormulas else { return [] }
        return document.table?.columns.filter { $0.key.hasPrefix("formula.") } ?? []
    }
}
