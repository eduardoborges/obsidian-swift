import SwiftUI
import VaultKit

/// A column header's context menu, the same wherever the header is clicked: a formula's own items, then the
/// column's.
struct ColumnHeaderMenu: View {
    let column: BaseTable.Column
    let document: BaseDocument

    var body: some View {
        if let key = column.formulaKey {
            Button("Edit Formula…") { document.openFormulaEditor(.formula(key)) }
            Divider()
            Button("Delete Formula", role: .destructive) { document.deleteFormula(key) }
            Divider()
        }
        BaseColumnMenuItems(column: column, document: document)
    }
}

/// What a column header's context menu holds, below a formula's own items: the column's summary, its place, its
/// width and hiding it. The Base menu leaves the summary out, since its own Summarize menu has it.
struct BaseColumnMenuItems: View {
    let column: BaseTable.Column
    let document: BaseDocument
    var includesSummaries = true

    var body: some View {
        if includesSummaries {
            Menu("Summarize") {
                SummaryMenuItems(column: column, document: document)
            }
            Divider()
        }
        Button("Move Column Left") { document.moveColumn(column.key, by: -1) }
            .disabled(!document.canMoveColumn(column.key, by: -1))
        Button("Move Column Right") { document.moveColumn(column.key, by: 1) }
            .disabled(!document.canMoveColumn(column.key, by: 1))
        Divider()
        Button("Resize Column…") { document.columnToResize = column.key }
        Button("Reset Column Size") { document.setColumnWidth(nil, forColumn: column.key) }
            .disabled(document.columnWidth(of: column.key) == nil)
        Divider()
        Button("Hide Column") { document.setColumn(column.key, shown: false) }
            .disabled(!document.canHideColumn(column.key))
    }
}

/// The summaries that fit a column's type and the ones the base defines, with the column's own checked, then Add
/// Summary… for a new one. The header's Summarize menu, the summary under the column and the Base menu share it.
struct SummaryMenuItems: View {
    let column: BaseTable.Column
    let document: BaseDocument

    var body: some View {
        let current = document.currentView?.summaries[column.key]
        ForEach(document.summaryChoices(for: column), id: \.self) { name in
            Toggle(name, isOn: Binding(
                get: { current == name },
                set: { _ in document.setSummary(name, forColumn: column.key) }
            ))
        }
        Divider()
        Button("Add Summary…") { document.openSummaryEditor(for: column.key) }
        if current != nil {
            Button("Remove Summary") { document.setSummary(nil, forColumn: column.key) }
        }
    }
}

extension View {
    /// Shows Add Summary in a popover while the document has it open on `column`. A click outside closes it and
    /// keeps what was typed.
    func summaryEditor(for column: BaseTable.Column, document: BaseDocument, vault: VaultModel) -> some View {
        popover(
            isPresented: Binding(
                get: { document.summaryEditor == column.key },
                set: { isPresented in
                    if !isPresented, document.summaryEditor == column.key { document.closeSummaryEditor() }
                }
            ),
            arrowEdge: .bottom
        ) {
            BaseSummaryEditor(document: document, column: column, vault: vault)
        }
    }
}

/// Defines a summary the base keeps in its `summaries`: a name and a formula over the column's `values`, with the
/// formula editor's suggestions and check, and what it gives for the rows on screen.
struct BaseSummaryEditor: View {
    let document: BaseDocument
    let column: BaseTable.Column
    let vault: VaultModel

    private enum Field {
        case name, formula
    }

    @FocusState private var focus: Field?
    /// The last draft shown, which the fields keep while the popover fades out after a save.
    @State private var shown = BaseDocument.SummaryDraft()

    private var draft: BaseDocument.SummaryDraft { document.summaryDrafts[column.key] ?? shown }

    var body: some View {
        let preview = document.summaryPreview(of: draft, column: column.key)
        VStack(alignment: .leading, spacing: 14) {
            Text("Add Summary")
                .font(.headline)
            Text("A formula over the values of “\(column.title)”, saved in the base so other columns can use it too.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Form {
                LabeledContent("Name") {
                    VStack(alignment: .leading, spacing: 4) {
                        TextField("Name", text: binding(\.name), prompt: Text("Summary name"))
                            .labelsHidden()
                            .focused($focus, equals: .name)
                            .onSubmit { document.saveSummary() }
                        if document.definesSummary(named: draft.name) {
                            Text("The base already has a summary with this name. Saving gives it this formula.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                LabeledContent("Formula") {
                    VStack(alignment: .leading, spacing: 4) {
                        FormulaExpressionField(
                            text: binding(\.formula), prompt: "values.filter(value).length", focus: $focus, focusValue: .formula,
                            suggestions: { document.summarySuggestions(for: $0) },
                            onSubmit: { document.saveSummary() }
                        )
                        if let problem = preview?.problem {
                            Label(problem, systemImage: "exclamationmark.triangle.fill")
                                .font(.callout)
                                .foregroundStyle(.red)
                        }
                    }
                }
            }
            .formStyle(.columns)

            GroupBox("Preview") {
                HStack {
                    Text("\(document.table?.rows.count ?? 0) values")
                        .foregroundStyle(.secondary)
                    Spacer()
                    if let value = preview?.values.first, !value.isEmpty {
                        BaseValueView(value: value, vault: vault)
                    }
                }
                .padding(4)
                .accessibilityElement(children: .combine)
            }

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { document.cancelSummary() }
                    .keyboardShortcut(.cancelAction)
                Button("Add") { document.saveSummary() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!draft.canSave)
            }
        }
        .padding(16)
        .frame(width: 420)
        .defaultFocus($focus, .name)
        .onExitCommand { document.cancelSummary() }
        .onChange(of: document.summaryDrafts[column.key], initial: true) { _, draft in
            if let draft { shown = draft }
        }
    }

    private func binding(_ field: WritableKeyPath<BaseDocument.SummaryDraft, String>) -> Binding<String> {
        Binding(
            get: { draft[keyPath: field] },
            set: { document.summaryDrafts[column.key]?[keyPath: field] = $0 }
        )
    }
}
