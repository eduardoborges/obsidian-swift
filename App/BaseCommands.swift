import SwiftUI
import VaultKit

/// The Base menu, for the base open in the window, and Insert New Base for the note open in the editor.
struct BaseCommands: Commands {
    let vault: VaultModel

    var body: some Commands {
        CommandMenu("Base") {
            Button("New Formula…") { vault.openBase?.openFormulaEditor(.new) }
                .keyboardShortcut("n", modifiers: [.command, .option])
                .disabled(vault.openBase?.canEditFormulas != true || vault.showsBaseSource)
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
            if let document = toolbarDocument {
                Menu("Show View") {
                    ForEach(Array((document.base?.views ?? []).enumerated()), id: \.offset) { index, view in
                        Toggle(view.name, isOn: Binding(get: { document.viewIndex == index }, set: { _ in document.viewIndex = index }))
                    }
                }
                ViewActions(document: document)
                Divider()
                Button("Results…") { document.openPanel = .results }
                Button("Sort…") { document.openPanel = .sort }
                Button("Group…") { document.openPanel = .group }
                Button("Filter…") { document.openPanel = .filter }
                Button("Properties…") { document.openPanel = .properties }
                Menu("Summarize") {
                    ForEach(document.table?.columns ?? []) { column in
                        Menu(column.title) {
                            SummaryMenuItems(column: column, document: document)
                        }
                    }
                }
                // Only a table shows summaries.
                .disabled(document.layoutKind != .table)
                // What a header's context menu does, for any column, from the keyboard.
                Menu("Columns") {
                    ForEach(document.table?.columns ?? []) { column in
                        Menu(column.title) {
                            BaseColumnMenuItems(column: column, document: document, includesSummaries: false)
                        }
                    }
                }
                Button("Edit Cell") { document.perform(.activate) }
                    .disabled(!document.canActivateActiveCell || document.layoutKind != .table)
                // Control-Space and Shift-Space do these in the table. Input sources can take Control-Space, so the
                // menu items carry no shortcut.
                Button("Select Columns") { document.perform(.selectColumns) }
                    .disabled(!document.hasSelection || document.layoutKind != .table)
                Button("Select Rows") { document.perform(.selectRows) }
                    .disabled(!document.hasSelection || document.layoutKind != .table)
                // No shortcut: ⌘⌫ deletes text in the search field and in a cell being edited.
                Button("Delete Selected Notes") { document.deleteSelectedRows() }
                    .disabled(!document.hasSelection || document.layoutKind != .table || document.selectedRows.isEmpty || !document.canDeleteRows)
                // What dragging does on a kanban board, from the keyboard.
                Menu("Kanban Columns") {
                    let columns = document.kanban?.columns ?? []
                    ForEach(Array(columns.enumerated()), id: \.element.id) { index, column in
                        Menu(BaseDocument.columnName(column)) {
                            KanbanColumnActions(column: column, index: index, count: columns.count, document: document)
                        }
                    }
                }
                .disabled(document.kanban?.canEdit != true)
                Menu("Move Card to Column") {
                    ForEach(cardDestinations(in: document)) { column in
                        Button(BaseDocument.columnName(column)) {
                            if let card = document.focusedCard { document.moveCard(card, toColumn: column.id) }
                        }
                    }
                }
                .disabled(cardDestinations(in: document).isEmpty)
                Button("Search Rows") { document.searchFocusRequest += 1 }
                    .keyboardShortcut("f", modifiers: [.command, .option])
                Divider()
                Button("New Note in View") { vault.createNote(inViewOf: document) }
                    .keyboardShortcut("n", modifiers: [.command, .control])
                Button("Copy Results") { document.copyResults() }
                Button("Export Results as CSV…") { document.exportCSV() }
            } else {
                // The same items, disabled, so the menu keeps its shape. A base with no views can still add one.
                Menu("Show View") {}.disabled(true)
                Menu("Add View") {
                    if let document = baseWithoutViews {
                        ForEach(BaseViewKind.allCases) { kind in
                            Button(kind.title, systemImage: kind.symbol) { document.addView(kind) }
                        }
                    }
                }
                .disabled(baseWithoutViews == nil)
                Group {
                    Button("Duplicate View") {}
                    Button("Rename View…") {}
                    Menu("View Type") {}
                    Divider()
                    Button("Move View Up") {}
                    Button("Move View Down") {}
                    Divider()
                    Button("Delete View") {}
                    Divider()
                    Button("Results…") {}
                    Button("Sort…") {}
                    Button("Group…") {}
                    Button("Filter…") {}
                    Button("Properties…") {}
                    Menu("Summarize") {}
                    Menu("Columns") {}
                    Button("Edit Cell") {}
                    Button("Select Columns") {}
                    Button("Select Rows") {}
                    Button("Delete Selected Notes") {}
                    Menu("Kanban Columns") {}
                    Menu("Move Card to Column") {}
                    Button("Search Rows") {}
                    Divider()
                    Button("New Note in View") {}
                        .keyboardShortcut("n", modifiers: [.command, .control])
                    Button("Copy Results") {}
                    Button("Export Results as CSV…") {}
                }
                .disabled(true)
            }
            Divider()
            Button("Insert New Base") { vault.insertNewBase() }
                .disabled(vault.openNote == nil || vault.mode != .editing)
        }
    }

    /// The base open on its own, whose view the toolbar commands change. Its table is on screen, not its source.
    private var toolbarDocument: BaseDocument? {
        guard let document = vault.openBase, document.canChangeBase, document.table != nil, !vault.showsBaseSource else { return nil }
        return document
    }

    /// The columns the kanban card with the keyboard can move to.
    private func cardDestinations(in document: BaseDocument) -> [BaseKanban.Column] {
        document.focusedCard.map(document.destinations(forCard:)) ?? []
    }

    /// The base open on its own when it has no views yet, so the only thing to do with it is add one.
    private var baseWithoutViews: BaseDocument? {
        guard let document = vault.openBase, document.canChangeBase, document.base?.views.isEmpty == true, !vault.showsBaseSource else { return nil }
        return document
    }

    /// The formula columns of the view on screen. Edit Formula lists only these, since its popover points at
    /// the column's header.
    private var formulas: [(key: String, title: String)] {
        // The source editor holds the file while it shows, so the menu leaves it alone.
        guard let document = vault.openBase, document.canEditFormulas, !vault.showsBaseSource else { return [] }
        return document.table?.columns.compactMap { column in column.formulaKey.map { ($0, column.title) } } ?? []
    }

    /// The base's other formulas, by title. One that only groups or filters rows has no header, so this is
    /// the only place to delete it.
    private var otherFormulas: [(key: String, title: String)] {
        guard let document = vault.openBase, document.canEditFormulas, !vault.showsBaseSource, let base = document.base else { return [] }
        let shown = Set(formulas.map(\.key))
        return base.formulas.keys.filter { !shown.contains($0) }
            .map { ($0, base.title(for: "formula." + $0)) }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }
}
