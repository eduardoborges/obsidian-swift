import SwiftUI
import VaultKit

/// A column's title. A formula's title opens its editor, and so does Edit Formula in its context menu,
/// which can also delete the formula.
struct ColumnHeader: View {
    let column: BaseTable.Column
    let document: BaseDocument
    let vault: VaultModel

    var body: some View {
        // An embed can't change its base, so its formula columns are just titles.
        if let key = column.formulaKey, !document.isEmbedded {
            let target = BaseDocument.FormulaTarget.formula(key)
            Button {
                document.openFormulaEditor(target)
            } label: {
                Label(column.title, systemImage: "function")
                    .labelStyle(.titleAndIcon)
            }
            .buttonStyle(.plain)
            .help("Edit Formula")
            .accessibilityHint("Edits the formula")
            .accessibilityAction(named: "Delete Formula") { document.deleteFormula(key) }
            .contextMenu {
                Button("Edit Formula…") { document.openFormulaEditor(target) }
                Divider()
                Button("Delete Formula", role: .destructive) { document.deleteFormula(key) }
                Divider()
                BaseColumnMenuItems(column: column, document: document)
            }
            .formulaEditor(for: target, document: document, vault: vault)
        } else {
            Text(column.title)
        }
    }
}

/// The button after the last column, which adds a formula column.
struct AddFormulaButton: View {
    let document: BaseDocument
    let vault: VaultModel

    var body: some View {
        Button("Add Formula", systemImage: "plus") {
            document.openFormulaEditor(.new)
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .help("Add Formula")
        .formulaEditor(for: .new, document: document, vault: vault)
    }
}

extension BaseTable.Column {
    /// The formula's key for a formula column, like `restantes` for `formula.restantes`.
    var formulaKey: String? {
        key.hasPrefix("formula.") ? String(key.dropFirst("formula.".count)) : nil
    }
}

extension BaseDocument.FormulaTarget {
    /// The id of the view the editor's popover points at, so the table can scroll it into view. Cells
    /// already use the column key as their id, so a header's id differs from it.
    var anchor: String {
        switch self {
        case .new: "add-formula"
        case .formula(let key): "formula-header:" + key
        }
    }
}

private extension View {
    /// Shows the editor in a popover while the document has it open. A click outside closes the popover,
    /// which reaches the document through the binding's setter.
    func formulaEditor(for target: BaseDocument.FormulaTarget, document: BaseDocument, vault: VaultModel) -> some View {
        id(target.anchor)
            .popover(
                isPresented: Binding(
                    get: { document.formulaEditor == target },
                    set: { isPresented in
                        if !isPresented, document.formulaEditor == target {
                            document.closeFormulaEditor()
                        }
                    }
                ),
                arrowEdge: .bottom
            ) {
                FormulaEditor(document: document, target: target, vault: vault)
            }
    }
}

/// Adds or edits a formula column: its name, its expression with suggestions as you type, and what it
/// gives for the first rows of the view. The text lives in the document, so it outlasts a reload of the
/// table and the popover closing.
struct FormulaEditor: View {
    let document: BaseDocument
    let target: BaseDocument.FormulaTarget
    let vault: VaultModel

    private enum Field {
        case name, expression
    }

    @FocusState private var focus: Field?
    /// The last draft shown. Once saved the document has none, and the fields keep this one while the
    /// popover fades out.
    @State private var shown = BaseFormulaEdit(key: nil, name: "", expression: "")

    private var draft: BaseFormulaEdit { document.formulaDrafts[target] ?? shown }
    private var isNew: Bool { target == .new }

    var body: some View {
        let rows = Array((document.table?.rows ?? []).prefix(5))
        let preview = document.formulaPreview(draft, rows: rows.map(\.item.path))
        VStack(alignment: .leading, spacing: 14) {
            Text(isNew ? "New Formula" : "Edit Formula")
                .font(.headline)

            Form {
                LabeledContent("Name") {
                    VStack(alignment: .leading, spacing: 4) {
                        TextField("Name", text: binding(\.name), prompt: Text("Column name"))
                            .labelsHidden()
                            .focused($focus, equals: .name)
                            .onSubmit { document.saveFormula() }
                        if let key {
                            Text("Other formulas use it as formula.\(key)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                    }
                }
                LabeledContent("Formula") {
                    VStack(alignment: .leading, spacing: 4) {
                        expressionField
                        if let problem = preview?.problem {
                            Label(problem, systemImage: "exclamationmark.triangle.fill")
                                .font(.callout)
                                .foregroundStyle(.red)
                        }
                    }
                }
            }
            .formStyle(.columns)

            FormulaPreviewBox(rows: rows, values: preview?.values ?? [], vault: vault)

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { document.cancelFormula() }
                    .keyboardShortcut(.cancelAction)
                Button(isNew ? "Add" : "Save") { document.saveFormula() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!draft.canSave)
            }
        }
        .padding(16)
        .frame(width: 420)
        .defaultFocus($focus, isNew ? .name : .expression)
        .onExitCommand { document.cancelFormula() }
        .onChange(of: document.formulaDrafts[target], initial: true) { _, draft in
            if let draft { shown = draft }
        }
    }

    private var expressionField: some View {
        FormulaExpressionField(
            text: binding(\.expression), prompt: "price * quantity", focus: $focus, focusValue: .expression,
            suggestions: { document.formulaSuggestions(for: $0, editing: target) },
            onSubmit: { document.saveFormula() }
        )
    }

    /// The key the formula has, or will have once it's saved.
    private var key: String? {
        if let key = draft.key { return key }
        guard !draft.name.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return document.base?.newFormulaKey(for: draft.name)
    }

    private func binding(_ field: WritableKeyPath<BaseFormulaEdit, String>) -> Binding<String> {
        Binding(
            get: { draft[keyPath: field] },
            set: { document.formulaDrafts[target]?[keyPath: field] = $0 }
        )
    }

}

/// The field a formula is typed in, with suggestions for the name at the caret. The formula editor uses it, and
/// so does the filter popover's raw expression.
struct FormulaExpressionField<Focus: Hashable>: View {
    @Binding var text: String
    let prompt: String
    var focus: FocusState<Focus?>.Binding
    let focusValue: Focus
    let suggestions: (String) -> [FormulaCompletion]
    let onSubmit: () -> Void

    @State private var selection: TextSelection?

    var body: some View {
        // Suggestions complete the name at the end of the text, so they only make sense with the caret there.
        TextField("Formula", text: $text, selection: $selection, prompt: Text(prompt), axis: .vertical)
            .labelsHidden()
            .font(.body.monospaced())
            .lineLimit(2...6)
            .focused(focus, equals: focusValue)
            .textInputSuggestions(caretIsAtEnd ? suggestions(text) : []) { completion in
                Label {
                    Text("\(completion.label)  \(Text(completion.detail).foregroundStyle(.secondary))")
                } icon: {
                    Image(systemName: Self.symbol(for: completion.kind))
                }
                .textInputCompletion(completion.text)
            }
            .onSubmit(onSubmit)
    }

    private var caretIsAtEnd: Bool {
        guard let selection else { return true }
        guard case .selection(let range) = selection.indices else { return false }
        return range.isEmpty && range.lowerBound >= text.endIndex
    }

    private static func symbol(for kind: FormulaCompletion.Kind) -> String {
        switch kind {
        case .property: "list.bullet"
        case .formula: "function"
        case .fileField: "doc"
        case .function, .method: "f.cursive"
        case .field: "number"
        }
    }
}

/// The first rows of the view, each with what the formula gives for it, shown as the table shows it.
private struct FormulaPreviewBox: View {
    let rows: [BaseTable.Row]
    let values: [BaseValue]
    let vault: VaultModel

    var body: some View {
        GroupBox("Preview") {
            if rows.isEmpty {
                Text("This view has no rows to preview.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                        GridRow {
                            Text(row.item.name)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .frame(maxWidth: 150, alignment: .leading)
                            result(values.indices.contains(index) ? values[index] : nil)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                .padding(4)
            }
        }
    }

    @ViewBuilder
    private func result(_ value: BaseValue?) -> some View {
        switch value {
        case .error(let message)?:
            // The table only says "Error"; here there's room for why.
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
                .lineLimit(2)
        case .link(let link)?:
            // Shown as text: following it from here, by click, keyboard or VoiceOver, would leave the base.
            Text(link.label)
                .foregroundStyle(.tint)
                .lineLimit(1)
        case .url(let address, _)?:
            // Shown as text too, so a click in the preview doesn't open the browser.
            Text(address)
                .foregroundStyle(.tint)
                .lineLimit(1)
        case let value?:
            BaseValueView(value: value, vault: vault)
        case nil:
            Text("")
        }
    }
}
