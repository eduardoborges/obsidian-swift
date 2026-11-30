import SwiftUI
import VaultKit

/// The sheet the board asks for: a file from the vault, a web page's address, a new note's name, a heading or
/// block of a note, or Export as Image's choices.
struct CanvasSheetView: View {
    let sheet: CanvasSheet
    let viewer: CanvasViewer
    let vault: VaultModel

    var body: some View {
        switch sheet {
        case .addFiles(let choice, let point):
            CanvasFilePicker(title: choice == .notes ? "Add Note from Vault" : "Add Media from Vault", action: "Add", choice: choice, vault: vault) { file in
                viewer.addFileCards([file], at: point)
            }
        case .swapFile(let node, let choice):
            CanvasFilePicker(title: "Swap File", action: "Swap", choice: choice, vault: vault) { file in
                viewer.swapFile(of: node, to: file)
            }
        case .background(let group):
            CanvasFilePicker(title: "Set Background", action: "Set", choice: .images, vault: vault) { file in
                viewer.setBackground(of: group, to: file.path)
            }
        case .webPage(let point):
            CanvasWebPageSheet { address in viewer.addWebPage(address, at: point) }
        case .changeAddress(let node):
            CanvasWebPageSheet(title: "Change URL", action: "Change", address: viewer.addressOfCard(node)) { address in
                viewer.setAddress(of: node, to: address)
            }
        case .convertToFile(let node):
            CanvasConvertSheet(text: viewer.textOfCard(node)) { name in viewer.convertToFile(node, name: name) }
        case .narrow(let node):
            CanvasNarrowSheet(node: node, viewer: viewer, vault: vault)
        case .connect(let node):
            CanvasConnectSheet(node: node, viewer: viewer)
        case .exportImage:
            CanvasExportSheet(viewer: viewer, vault: vault)
        }
    }
}

extension CanvasViewer {
    /// A text card's Markdown, or `""`.
    func textOfCard(_ id: String) -> String {
        if case .text(let text)? = scene?.node(withID: id)?.content { text } else { "" }
    }

    /// A web page card's address, or `""`.
    func addressOfCard(_ id: String) -> String {
        if case .link(let address)? = scene?.node(withID: id)?.content { address } else { "" }
    }
}

/// A searchable list of the vault's files of one kind. Typing narrows it as the quick switcher does, the arrow
/// keys move through it, and Return picks the file.
struct CanvasFilePicker: View {
    let title: String
    let action: String
    let choice: CanvasFileChoice
    let vault: VaultModel
    let onPick: (VaultItem) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var catalog: QuickOpenCatalog?
    @State private var selection: String?
    @FocusState private var fieldHasFocus: Bool

    private var files: [VaultItem] {
        guard let catalog else { return [] }
        return catalog.rows(for: query, recent: [], limit: 200).compactMap { row in
            if case .file(let file) = row, file.alias == nil { file.item } else { nil }
        }
    }

    var body: some View {
        let files = files
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.headline)
            TextField("Search", text: $query, prompt: Text("Type part of a file name"))
                .textFieldStyle(.roundedBorder)
                .focused($fieldHasFocus)
                .onSubmit { pick(selection.flatMap { id in files.first { $0.path == id } } ?? files.first) }
                .onKeyPress(.downArrow) { move(by: 1, in: files) }
                .onKeyPress(.upArrow) { move(by: -1, in: files) }
                .accessibilityLabel("Search files")
            Group {
                if files.isEmpty {
                    ContentUnavailableView(
                        catalog == nil ? "Loading" : "No Matching Files",
                        systemImage: "doc.questionmark",
                        description: Text(query.isEmpty ? "The vault has no files of this kind." : "No file’s name matches “\(query)”.")
                    )
                } else {
                    List(files, id: \.path, selection: $selection) { file in
                        CanvasFileRow(file: file)
                            .contentShape(.rect)
                            .onTapGesture(count: 2) { pick(file) }
                    }
                    .listStyle(.inset)
                }
            }
            .frame(minHeight: 280)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(action) { pick(selection.flatMap { id in files.first { $0.path == id } }) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(selection == nil)
            }
        }
        .padding(20)
        .frame(width: 480)
        .onAppear {
            catalog = QuickOpenCatalog(files: vault.tree.allFiles.filter(choice.includes))
            fieldHasFocus = true
        }
        .onChange(of: query) { selection = self.files.first?.path }
    }

    private func move(by offset: Int, in files: [VaultItem]) -> KeyPress.Result {
        guard !files.isEmpty else { return .ignored }
        let index = selection.flatMap { id in files.firstIndex { $0.path == id } } ?? (offset > 0 ? -1 : files.count)
        selection = files[min(max(index + offset, 0), files.count - 1)].path
        return .handled
    }

    private func pick(_ file: VaultItem?) {
        guard let file else {
            NSSound.beep()
            return
        }
        dismiss()
        onPick(file)
    }
}

private struct CanvasFileRow: View {
    let file: VaultItem

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 1) {
                Text(file.name)
                    .lineLimit(1)
                let folder = file.path.split(separator: "/").dropLast().joined(separator: " › ")
                if !folder.isEmpty {
                    Text(folder)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
        } icon: {
            Image(systemName: file.symbolName)
        }
        .help(file.path)
        .accessibilityLabel(file.path)
    }
}

/// Add Web Page and Change URL: asks for the address of the page a card shows.
struct CanvasWebPageSheet: View {
    var title = "Add Web Page"
    var action = "Add"
    /// The address the field starts with.
    @State var address = ""
    let onSave: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    /// An address with a scheme as typed, or `https://` in front of one typed without, as a browser does.
    private var url: String? {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains(" ") else { return nil }
        let full = trimmed.contains("://") || trimmed.hasPrefix("mailto:") ? trimmed : "https://" + trimmed
        guard let url = URL(string: full), url.scheme != nil, url.host() != nil || url.scheme == "mailto" else { return nil }
        return full
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.headline)
            TextField("Address", text: $address, prompt: Text("https://obsidian.md"))
                .textFieldStyle(.roundedBorder)
                .onSubmit(save)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(action, action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(url == nil)
            }
        }
        .padding(20)
        .frame(width: 420)
    }

    private func save() {
        guard let url else {
            NSSound.beep()
            return
        }
        dismiss()
        onSave(url)
    }
}

/// Convert to File: asks for the name of the note a text card becomes.
struct CanvasConvertSheet: View {
    let text: String
    /// Returns why the note couldn't be made, or `nil` once it is.
    let onSave: (String) -> String?
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Convert to File")
                .font(.headline)
            Text("The card becomes a new note with its text, where new notes go in this vault.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            TextField("Name", text: $name, prompt: Text("Note name"))
                .textFieldStyle(.roundedBorder)
                .onSubmit(save)
            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.red)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Convert", action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 420)
        .onAppear { name = Self.suggestedName(for: text) }
        .onChange(of: error) { _, message in
            if let message { AccessibilityNotification.Announcement(message).post() }
        }
    }

    private func save() {
        error = onSave(name)
        if error == nil { dismiss() }
    }

    /// The card's first line, without Markdown's heading and list marks, as a starting point.
    static func suggestedName(for text: String) -> String {
        let firstLine = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        let name = firstLine.trimmingCharacters(in: CharacterSet(charactersIn: "#>-*+[] \t"))
            .filter { !NewNoteName.reservedCharacters.contains($0) && $0 != "/" }
        return String(name.prefix(80)).trimmingCharacters(in: .whitespaces)
    }
}

/// Narrow to Heading or Block: the note's headings and block ids, from the vault index.
struct CanvasNarrowSheet: View {
    let node: String
    let viewer: CanvasViewer
    let vault: VaultModel
    @Environment(\.dismiss) private var dismiss
    @State private var targets: [Target]?
    @State private var selection: String?

    struct Target: Identifiable, Hashable {
        /// `#Heading` or `#^block`, as the file writes a subpath.
        let subpath: String
        let title: String
        let level: Int
        let isBlock: Bool

        var id: String { subpath }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Narrow to Heading or Block")
                .font(.headline)
            Group {
                if let targets, !targets.isEmpty {
                    List(targets, selection: $selection) { target in
                        Label(target.title, systemImage: target.isBlock ? "square.dashed" : "number")
                            .padding(.leading, CGFloat(max(target.level - 1, 0)) * 12)
                            .contentShape(.rect)
                            .onTapGesture(count: 2) { pick(target.subpath) }
                    }
                    .listStyle(.inset)
                } else if targets == nil {
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ContentUnavailableView("No Headings or Blocks", systemImage: "number", description: Text("This note has no headings or block ids to narrow to."))
                }
            }
            .frame(minHeight: 260)
            HStack {
                Button("Show Whole Note") { pick(nil) }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Narrow") { pick(selection) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(selection == nil)
            }
        }
        .padding(20)
        .frame(width: 440)
        .task { targets = await loadTargets() }
    }

    private func loadTargets() async -> [Target] {
        guard case .file(let path, _)? = viewer.scene?.node(withID: node)?.content,
              let metadata = await vault.index.entry(atPath: path)?.metadata else { return [] }
        let headings = metadata.headings.map { Target(subpath: "#" + $0.text, title: $0.text, level: $0.level, isBlock: false) }
        let blocks = metadata.blockIDs.map { Target(subpath: "#^" + $0, title: "^" + $0, level: 1, isBlock: true) }
        return headings + blocks
    }

    private func pick(_ subpath: String?) {
        dismiss()
        viewer.narrow(node, to: subpath)
    }
}

/// Connect To…: the other cards and groups, which a typed name narrows, for a connection made without dragging.
struct CanvasConnectSheet: View {
    let node: String
    let viewer: CanvasViewer
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var selection: String?
    @FocusState private var fieldHasFocus: Bool

    /// The other nodes, cards top to bottom and then groups, as Tab reaches the cards.
    private var targets: [CanvasNode] {
        guard let scene = viewer.scene else { return [] }
        // A node whose id another one took first isn't drawn, so it isn't offered either.
        var seen: Set<String> = [node]
        let others = (scene.cardsInReadingOrder + scene.nodes.filter(\.isGroup)).filter { seen.insert($0.id).inserted }
        let query = query.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return others }
        return others.filter { $0.accessibilityTitle.localizedStandardContains(query) }
    }

    var body: some View {
        let targets = targets
        VStack(alignment: .leading, spacing: 12) {
            Text("Connect To")
                .font(.headline)
            TextField("Search", text: $query, prompt: Text("Type part of a card’s text or name"))
                .textFieldStyle(.roundedBorder)
                .focused($fieldHasFocus)
                .onSubmit { pick(selection ?? targets.first?.id) }
                .onKeyPress(.downArrow) { move(by: 1, in: targets) }
                .onKeyPress(.upArrow) { move(by: -1, in: targets) }
                .accessibilityLabel("Search cards")
            Group {
                if targets.isEmpty {
                    ContentUnavailableView(
                        "No Cards to Connect To",
                        systemImage: "rectangle.connected.to.line.below",
                        description: Text(query.isEmpty ? "This canvas has no other card or group." : "No card matches “\(query)”.")
                    )
                } else {
                    List(targets, selection: $selection) { target in
                        Text(target.accessibilityTitle)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .contentShape(.rect)
                            .onTapGesture(count: 2) { pick(target.id) }
                    }
                    .listStyle(.inset)
                }
            }
            .frame(minHeight: 260)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Connect") { pick(selection) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(selection == nil)
            }
        }
        .padding(20)
        .frame(width: 440)
        .onAppear { fieldHasFocus = true }
        .onChange(of: query) { selection = self.targets.first?.id }
    }

    private func move(by offset: Int, in targets: [CanvasNode]) -> KeyPress.Result {
        guard !targets.isEmpty else { return .ignored }
        let index = selection.flatMap { id in targets.firstIndex { $0.id == id } } ?? (offset > 0 ? -1 : targets.count)
        selection = targets[min(max(index + offset, 0), targets.count - 1)].id
        return .handled
    }

    private func pick(_ target: String?) {
        guard let target else {
            NSSound.beep()
            return
        }
        dismiss()
        viewer.connect(from: node, to: target)
    }
}
