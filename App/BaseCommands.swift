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
                ForEach(formulas, id: \.key) { formula in
                    Button("\(formula.title)…") { vault.openBase?.openFormulaEditor(.formula(formula.key)) }
                }
            }
            .disabled(formulas.isEmpty)
            Menu("Delete Formula") {
                ForEach(formulas, id: \.key) { formula in
                    Button(formula.title, role: .destructive) { vault.openBase?.deleteFormula(formula.key) }
                }
            }
            .disabled(formulas.isEmpty)
        }
    }

    /// The formula columns of the view on screen. Their headers edit and delete them, so a formula the view
    /// doesn't show isn't listed.
    private var formulas: [(key: String, title: String)] {
        guard let document = vault.openBase, document.canEditFormulas else { return [] }
        return document.table?.columns.compactMap { column in column.formulaKey.map { ($0, column.title) } } ?? []
    }
}
