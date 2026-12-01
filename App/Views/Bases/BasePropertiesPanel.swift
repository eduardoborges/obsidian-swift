import SwiftUI
import VaultKit

/// The view's columns: checked ones show, in the order dragged, each under the name typed for it. Add Formula
/// opens the formula editor on a new column.
struct BasePropertiesPanel: View {
    let document: BaseDocument

    var body: some View {
        let order = document.currentView?.order ?? []
        // A view without `order` shows only the name column.
        let shown = order.isEmpty ? ["file.name"] : order
        let hidden = document.columnChoices.filter { !shown.contains($0) }
        VStack(alignment: .leading, spacing: 10) {
            Text("Properties").font(.headline)
            List {
                Section("Shown") {
                    ForEach(Array(shown.enumerated()), id: \.offset) { position, key in
                        PropertyRow(key: key, isShown: true, document: document, canHide: !order.isEmpty)
                            // The row keeps the name typed, so it has to follow its column when columns move.
                            .id(key)
                            .contextMenu {
                                Button("Move Up") { document.moveColumn(from: position, to: position - 1) }
                                    .disabled(position == 0 || order.isEmpty)
                                Button("Move Down") { document.moveColumn(from: position, to: position + 1) }
                                    .disabled(position == shown.count - 1 || order.isEmpty)
                            }
                    }
                    .onMove { source, destination in
                        guard !order.isEmpty, let from = source.first else { return }
                        document.moveColumn(from: from, to: destination > from ? destination - 1 : destination)
                    }
                }
                Section("Hidden") {
                    ForEach(hidden, id: \.self) { key in
                        PropertyRow(key: key, isShown: false, document: document, canHide: true)
                    }
                }
            }
            .frame(height: 320)
            Button("Add Formula", systemImage: "function") {
                document.openPanel = nil
                // The formula editor's popover hangs off the table, so it waits for this one to close.
                Task {
                    try? await Task.sleep(for: .milliseconds(300))
                    document.openFormulaEditor(.new)
                }
            }
            .buttonStyle(.borderless)
            .disabled(!document.canEditFormulas)
        }
        .padding(14)
        .frame(width: 340, alignment: .leading)
    }
}

/// A column's checkbox and the name its header shows, which can be typed over.
private struct PropertyRow: View {
    let key: String
    let isShown: Bool
    let document: BaseDocument
    let canHide: Bool

    @State private var name = ""
    /// The name as last loaded or saved. Leaving the field saves only a change from it, so a field left alone
    /// doesn't put back a name that Undo took away while the popover was open.
    @State private var savedName = ""
    @FocusState private var isNaming: Bool

    var body: some View {
        let title = document.base?.title(for: key) ?? key
        HStack(spacing: 8) {
            Toggle("Show \(title)", isOn: Binding(get: { isShown }, set: { document.setColumn(key, shown: $0) }))
                .labelsHidden()
                .disabled(isShown && !canHide)
            TextField(key, text: $name, prompt: Text(key))
                .textFieldStyle(.plain)
                .focused($isNaming)
                .onSubmit(saveName)
                // A name typed and left, by a click elsewhere or by closing the popover, is kept too.
                .onChange(of: isNaming) { _, isNaming in if !isNaming { saveName() } }
                .onDisappear(perform: saveName)
                .help("The name the column's header shows. Clear it for the default.")
                .accessibilityLabel("Name of \(title)")
            Text(key)
                .font(.caption)
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
        .onAppear {
            name = title
            savedName = name
        }
        // Renames made elsewhere, like Undo, show here too, unless the field holds a name not yet saved.
        .onChange(of: title) { _, title in
            if name == savedName { name = title }
            savedName = title
        }
    }

    private func saveName() {
        guard name != savedName else { return }
        document.renameColumn(key, to: name)
        savedName = name
    }
}
