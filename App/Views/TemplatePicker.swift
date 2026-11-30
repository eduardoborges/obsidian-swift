import SwiftUI
import VaultKit

/// Insert Template: the notes in the vault's template folder. Typing narrows the list, the arrow keys pick a
/// template, and Return or a double click inserts it at the caret.
struct TemplatePicker: View {
    let vault: VaultModel
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var selection: String?
    /// Set once a template is on its way, since Return reaches both the search field and the Insert button.
    @State private var hasPicked = false
    @FocusState private var isSearchFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Insert a template")
                .font(.headline)
            TextField("Search Templates", text: $search, prompt: Text("Search templates"))
                .textFieldStyle(.roundedBorder)
                .focused($isSearchFocused)
                .accessibilityLabel("Search templates")
                .onKeyPress(.downArrow) { step(1) }
                .onKeyPress(.upArrow) { step(-1) }
                .onSubmit(insert)
                .disabled(vault.templates.isEmpty)
            List(templates, id: \.path, selection: $selection) { template in
                TemplateRow(template: template, folder: vault.config.templates.folder)
                    .tag(template.path)
            }
            .contextMenu(forSelectionType: String.self) { _ in
            } primaryAction: { paths in
                selection = paths.first
                insert()
            }
            .overlay { emptyState }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Insert") { insert() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(selection == nil)
                    .help("Insert the template at the caret")
            }
        }
        .padding(20)
        .frame(width: 440, height: 420)
        .onAppear {
            selection = templates.first?.path
            isSearchFocused = true
        }
        .onChange(of: search) {
            selection = templates.first?.path
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        let folder = vault.config.templates.folder
        if folder.isEmpty {
            ContentUnavailableView(
                "No Template Folder", systemImage: "doc.on.doc",
                description: Text("Pick a template folder in Obsidian’s Templates settings, then put notes in it.")
            )
        } else if vault.tree.item(atPath: folder)?.kind != .folder {
            ContentUnavailableView(
                "Template Folder Not Found", systemImage: "folder.badge.questionmark",
                description: Text("“\(folder)” isn’t a folder in this vault. Check the template folder in Obsidian’s Templates settings.")
            )
        } else if vault.templates.isEmpty {
            ContentUnavailableView(
                "No Templates", systemImage: "doc.on.doc",
                description: Text("Notes in “\(folder)” show up here as templates.")
            )
        } else if templates.isEmpty {
            ContentUnavailableView.search(text: search)
        }
    }

    /// The templates whose path matches the search, ignoring case and accents.
    private var templates: [VaultItem] {
        let query = search.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return vault.templates }
        return vault.templates.filter { $0.path.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    }

    private func step(_ offset: Int) -> KeyPress.Result {
        let templates = templates
        guard !templates.isEmpty else { return .handled }
        let current = selection.flatMap { path in templates.firstIndex { $0.path == path } } ?? -offset
        let template = templates[min(max(current + offset, 0), templates.count - 1)]
        selection = template.path
        // The caret stays in the search field, so VoiceOver wouldn't read the row on its own.
        AccessibilityNotification.Announcement(template.name).post()
        return .handled
    }

    private func insert() {
        guard !hasPicked, let path = selection, let template = vault.tree.item(atPath: path) else { return }
        hasPicked = true
        dismiss()
        // Once the sheet is gone, the note's window has the keyboard again and takes the text.
        Task {
            try? await Task.sleep(for: .milliseconds(50))
            vault.insertTemplate(template)
        }
    }
}

/// A template's name, with the folders it sits in below the template folder under it.
private struct TemplateRow: View {
    let template: VaultItem
    let folder: String

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 1) {
                Text(template.name)
                    .lineLimit(1)
                if let subfolder {
                    Text(subfolder)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        } icon: {
            Image(systemName: "doc.text")
        }
    }

    private var subfolder: String? {
        let components = template.path.dropFirst(folder.count + 1).split(separator: "/").dropLast()
        return components.isEmpty ? nil : components.joined(separator: " › ")
    }
}
