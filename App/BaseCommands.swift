import SwiftUI
import VaultKit

/// The Base menu, for the base open in the window, and Insert New Base for the note open in the editor.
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
                if !otherFormulas.isEmpty {
                    Section("Not in This View") {
                        ForEach(otherFormulas, id: \.key) { formula in
                            Button(formula.title, role: .destructive) { vault.openBase?.deleteFormula(formula.key) }
                        }
                    }
                }
            }
            .disabled(formulas.isEmpty && otherFormulas.isEmpty)
            Divider()
            Button("Insert New Base") { vault.insertNewBase() }
                .disabled(vault.openNote == nil || vault.mode != .editing)
        }
    }

    /// The formula columns of the view on screen. Edit Formula lists only these, since its popover points at
    /// the column's header.
    private var formulas: [(key: String, title: String)] {
        guard let document = vault.openBase, document.canEditFormulas else { return [] }
        return document.table?.columns.compactMap { column in column.formulaKey.map { ($0, column.title) } } ?? []
    }

    /// The base's other formulas, by title. One that only groups or filters rows has no header, so this is
    /// the only place to delete it.
    private var otherFormulas: [(key: String, title: String)] {
        guard let document = vault.openBase, document.canEditFormulas, let base = document.base else { return [] }
        let shown = Set(formulas.map(\.key))
        return base.formulas.keys.filter { !shown.contains($0) }
            .map { ($0, base.title(for: "formula." + $0)) }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }
}
