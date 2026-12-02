import SwiftUI
import VaultKit

/// Settings › File to open: the file Default file to open names. A click shows `OpeningFileChooser` to pick another.
struct OpeningFileButton: View {
    let path: String
    let vault: VaultModel

    var body: some View {
        HStack(spacing: 6) {
            Button {
                vault.isChoosingOpeningFile = true
            } label: {
                Label(title, systemImage: symbol)
            }
            .help("Choose the file that opens with the vault")
            if !path.isEmpty {
                Button("Clear", systemImage: "xmark.circle.fill") {
                    vault.changeOpeningBehavior(to: "file:")
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help("Open no file")
            }
        }
    }

    private var file: VaultItem? {
        OpeningBehavior.file(named: path, in: vault.tree)
    }

    /// The path without `.md`, as Obsidian shows it.
    private var title: String {
        guard !path.isEmpty else { return "No File Selected" }
        let shown = path.hasSuffix(".md") ? String(path.dropLast(3)) : path
        return file == nil ? "\(shown) (missing)" : shown
    }

    private var symbol: String {
        guard !path.isEmpty else { return "doc" }
        return file?.symbolName ?? "questionmark.square.dashed"
    }
}

/// Picks the file that opens with the vault. Typing narrows the list, the arrow keys pick a file, and Return or a
/// double click chooses it.
struct OpeningFileChooser: View {
    let vault: VaultModel
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var selection: String?
    @FocusState private var isSearchFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Choose the file to open with the vault")
                .font(.headline)
            TextField("Search Files", text: $search, prompt: Text("Search files"))
                .textFieldStyle(.roundedBorder)
                .focused($isSearchFocused)
                .accessibilityLabel("Search files")
                .onKeyPress(.downArrow) { step(1) }
                .onKeyPress(.upArrow) { step(-1) }
                .onSubmit(choose)
            ScrollViewReader { proxy in
                List(files, id: \.path, selection: $selection) { file in
                    ItemRow(item: file, showsFolder: true)
                        .tag(file.path)
                }
                .contextMenu(forSelectionType: String.self) { _ in
                } primaryAction: { paths in
                    selection = paths.first
                    choose()
                }
                .onAppear {
                    if let current { proxy.scrollTo(current, anchor: .center) }
                }
            }
            .overlay {
                if vault.tree.allFiles.isEmpty {
                    ContentUnavailableView("No Files", systemImage: "doc", description: Text("Files you add to the vault show up here."))
                } else if files.isEmpty {
                    ContentUnavailableView.search(text: search)
                }
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Choose") { choose() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(selection == nil)
            }
        }
        .padding(20)
        .frame(width: 440, height: 460)
        .onAppear {
            selection = current ?? files.first?.path
            isSearchFocused = true
        }
        .onChange(of: search) {
            selection = files.first?.path
        }
    }

    /// The file picked now, if the vault has it.
    private var current: String? {
        guard case .file(let path) = vault.config.openingBehavior else { return nil }
        return OpeningBehavior.file(named: path, in: vault.tree)?.path
    }

    /// The vault's files whose path matches the search, ignoring case and accents, in the sidebar's order.
    private var files: [VaultItem] {
        let files = vault.tree.allFiles
        let query = search.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return files }
        return files.filter { $0.path.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    }

    private func step(_ offset: Int) -> KeyPress.Result {
        let paths = files.map(\.path)
        guard !paths.isEmpty else { return .handled }
        let current = selection.flatMap(paths.firstIndex(of:)) ?? -offset
        selection = paths[min(max(current + offset, 0), paths.count - 1)]
        return .handled
    }

    private func choose() {
        guard let path = selection else { return }
        dismiss()
        vault.changeOpeningBehavior(to: "file:" + path)
    }
}
