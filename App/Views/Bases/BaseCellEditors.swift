import SwiftUI
import VaultKit

extension View {
    /// The keys a cell being edited shares with the table: Escape lets the edit go, and Tab and Shift-Tab save
    /// it and move on to the next cell, as in Obsidian. Each hands the keyboard back to the table.
    func cellEditingKeys(document: BaseDocument, focus: FocusState<BaseTableFocus?>.Binding) -> some View {
        onExitCommand {
            document.cancelEdit()
            if !document.isEmbedded { focus.wrappedValue = .table }
        }
        .onKeyPress(keys: [.tab, BaseTableFocus.backtab]) { press in
            guard !document.isEmbedded, document.commitEdit() else { return .ignored }
            let back = press.key == BaseTableFocus.backtab || press.modifiers.contains(.shift)
            document.perform(.move(back ? .previous : .next, extending: false))
            focus.wrappedValue = .table
            return .handled
        }
    }

    /// Lists the notes or tags that finish what's typed in the cell, as `BaseDocument.suggestions(for:)` finds
    /// them. Picking one puts it in the field.
    func cellSuggestions(for cell: BaseDocument.Cell, document: BaseDocument) -> some View {
        textInputSuggestions(document.suggestions(for: cell)) { item in
            Label {
                if case .tag(_, let count) = item.suggestion.kind {
                    Text("\(item.suggestion.title)  \(Text("\(count)").foregroundStyle(.secondary))")
                } else {
                    Text(item.suggestion.title)
                }
            } icon: {
                Image(systemName: Self.symbol(for: item.suggestion.kind))
            }
            .textInputCompletion(item.completedDraft)
        }
        .task(id: document.editing) { await document.loadSuggestions() }
    }

    private static func symbol(for kind: LinkSuggestion.Kind) -> String {
        switch kind {
        case .tag: "number"
        case .alias: "arrowshape.turn.up.right"
        default: "doc.text"
        }
    }
}

/// A date cell being edited: the system's date picker and a button that clears the date. Return or a click
/// elsewhere saves the date picked, and Escape puts the cell back as it was.
struct BaseDateField: View {
    let cell: BaseDocument.Cell
    let title: String
    let type: PropertyType
    let document: BaseDocument
    var focus: FocusState<BaseTableFocus?>.Binding

    var body: some View {
        // A line of text sets the cell's height, so the row keeps its own. The picker is a little taller and spills
        // into the cell's padding.
        Text(verbatim: " ")
            .hidden()
            .frame(maxWidth: .infinity)
            .overlay(alignment: .leading) {
                HStack(spacing: 4) {
                    DatePicker(
                        title,
                        selection: Binding(
                            get: { type.date(fromEditingText: document.draft) ?? .now },
                            set: { document.pickDate($0) }
                        ),
                        displayedComponents: type == .dateTime ? [.date, .hourAndMinute] : [.date]
                    )
                    .labelsHidden()
                    .datePickerStyle(.compact)
                    .focused(focus, equals: .cell(cell))
                    .onKeyPress(.return) {
                        if document.commitEdit(), !document.isEmbedded { focus.wrappedValue = .table }
                        return .handled
                    }
                    .cellEditingKeys(document: document, focus: focus)
                    Button {
                        document.draft = ""
                        if document.commitEdit(), !document.isEmbedded { focus.wrappedValue = .table }
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.tertiary)
                    .help(type == .dateTime ? "Clear the date and time" : "Clear the date")
                    .accessibilityLabel("Clear \(title)")
                }
                .fixedSize()
            }
    }
}
