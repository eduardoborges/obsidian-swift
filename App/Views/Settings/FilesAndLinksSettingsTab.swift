import SwiftUI
import VaultKit

/// Obsidian's Files and links settings, one control per `app.json` key, and who opens `obsidian://` links on
/// this Mac.
struct FilesAndLinksSettingsTab: View {
    let settings: SettingBindings
    let vault: VaultModel
    let links: ObsidianLinks
    @State private var newFilter = ""
    /// Chosen in the picker before its folder or name is typed, since the setting can't hold the choice alone.
    @State private var attachmentChoice: AttachmentLocation?

    var body: some View {
        Form {
            Section("Files") {
                Picker(selection: openingChoice) {
                    Text("Last Opened Files").tag("")
                    Text("New Note").tag("new")
                    Text("Specific File").tag("file:")
                    // Obsidian offers it only while Daily notes is on, but a vault set to it keeps the choice.
                    if vault.config.corePlugins.isEnabled(CorePlugins.dailyNotes) || openingChoice.wrappedValue == "daily" {
                        Text("Daily Note").tag("daily")
                    }
                } label: {
                    Text("Default file to open")
                    Text("What opens with the vault, after the files left open last time.")
                }
                if case .file(let path) = vault.config.openingBehavior {
                    LabeledContent {
                        OpeningFileButton(path: path, vault: vault)
                    } label: {
                        Text("File to open")
                        Text("Opens each time the vault does.")
                    }
                }
                Toggle(isOn: settings[\.promptDelete]) {
                    Text("Confirm file deletion")
                    Text("Ask before a file or folder is deleted.")
                }
                Picker(selection: settings[\.trashOption]) {
                    Text("Move to System Trash").tag(AppSettings.TrashOption.system)
                    Text("Move to Vault Trash (.trash Folder)").tag(AppSettings.TrashOption.local)
                    Text("Delete Permanently").tag(AppSettings.TrashOption.none)
                } label: {
                    Text("Deleted files")
                }
                Picker(selection: settings[\.newFileLocation]) {
                    Text("Vault Folder").tag(AppSettings.NewFileLocation.root)
                    Text("Same Folder as Current File").tag(AppSettings.NewFileLocation.current)
                    Text("In the Folder Specified Below").tag(AppSettings.NewFileLocation.folder)
                } label: {
                    Text("Default location for new notes")
                    Text("Where File › New Note and the quick switcher put a new note.")
                }
                if settings.current.newFileLocation == .folder {
                    Picker("Folder to create new notes in", selection: newNoteFolder) {
                        Text("Vault Folder").tag("")
                        ForEach(folderChoices(including: newNoteFolder.wrappedValue), id: \.self) { folder in
                            Text(folderTitle(folder)).tag(folder)
                        }
                    }
                }
            }

            Section("Links") {
                Toggle(isOn: settings[\.alwaysUpdateLinks].replacingNil(with: false)) {
                    Text("Automatically update internal links")
                    Text("Update links after a rename or move without asking first.")
                }
                Picker(selection: settings[\.newLinkFormat]) {
                    Text("Shortest Path When Possible").tag(AppSettings.LinkFormat.shortest)
                    Text("Relative Path to File").tag(AppSettings.LinkFormat.relative)
                    Text("Absolute Path in Vault").tag(AppSettings.LinkFormat.absolute)
                } label: {
                    Text("New link format")
                }
                Toggle(isOn: Binding(get: { !settings.current.useMarkdownLinks }, set: { settings[\.useMarkdownLinks].wrappedValue = !$0 })) {
                    Text("Use [[Wikilinks]]")
                    Text("Off, new links are Markdown links: [Note](Note.md).")
                }
                Toggle(isOn: settings[\.showUnsupportedFiles]) {
                    Text("Show all file types")
                    Text("Show files of any type in the sidebar and let links reach them, even ones Obsidian can't open.")
                }
            }

            Section("Attachments") {
                Picker("Default location for new attachments", selection: attachmentLocation) {
                    ForEach(AttachmentLocation.allCases, id: \.self) { location in
                        Text(location.title).tag(location)
                    }
                }
                switch attachmentLocation.wrappedValue {
                case .folder:
                    SettingTextField(
                        title: "Attachment folder path", prompt: "Attachments",
                        value: AttachmentLocation.folderValue(settings.current.attachmentFolderPath)
                    ) { path in
                        guard !path.isEmpty else { return }
                        attachmentChoice = nil
                        settings[\.attachmentFolderPath].wrappedValue = path
                    }
                case .subfolder:
                    SettingTextField(
                        title: "Subfolder name", prompt: "attachments",
                        value: AttachmentLocation.subfolderValue(settings.current.attachmentFolderPath)
                    ) { name in
                        guard !name.isEmpty else { return }
                        attachmentChoice = nil
                        settings[\.attachmentFolderPath].wrappedValue = "./" + name
                    }
                default:
                    EmptyView()
                }
            }

            Section {
                ForEach(settings.current.userIgnoreFilters, id: \.self) { filter in
                    HStack {
                        Text(filter)
                            .font(.body.monospaced())
                        Spacer()
                        Button("Remove", systemImage: "minus.circle") {
                            vault.changeSettings { $0.userIgnoreFilters.removeAll { $0 == filter } }
                        }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Remove \(filter)")
                        .help("Stop excluding “\(filter)”")
                    }
                }
                HStack {
                    TextField("New filter", text: $newFilter, prompt: Text("Archive/ or /\\.excalidraw/"))
                        .labelsHidden()
                        .onSubmit(addFilter)
                    Button("Add", action: addFilter)
                        .disabled(newFilter.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            } header: {
                Text("Excluded Files")
            } footer: {
                Text("A path from the vault folder, or a regular expression between slashes. The quick switcher and search list these files last.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            ObsidianLinksSection(links: links)
        }
        .formStyle(.grouped)
        // Outside the form, whose style would line the search field's text up on the right.
        .sheet(isPresented: Bindable(vault).isChoosingOpeningFile) {
            OpeningFileChooser(vault: vault)
        }
    }

    // MARK: Default file to open

    /// The Default file to open choice, with a `file:` setting's path left out.
    private var openingChoice: Binding<String> {
        Binding {
            if case .file = vault.config.openingBehavior { return "file:" }
            return vault.config.openingBehavior.setting
        } set: { choice in
            // Picking Specific File again would drop the file.
            guard choice != openingChoice.wrappedValue else { return }
            vault.changeOpeningBehavior(to: choice)
        }
    }

    // MARK: New notes

    /// `newFileFolderPath` without slashes at either end, `""` for the vault folder.
    private var newNoteFolder: Binding<String> {
        Binding {
            settings.current.newFileFolderPath.split(separator: "/").joined(separator: "/")
        } set: { folder in
            settings[\.newFileFolderPath].wrappedValue = folder.isEmpty ? "/" : folder
        }
    }

    /// The vault's folders, and `current` too when it names a folder the vault doesn't have.
    private func folderChoices(including current: String) -> [String] {
        let folders = vault.tree.folderPaths
        return current.isEmpty || folders.contains(current) ? folders : [current] + folders
    }

    private func folderTitle(_ folder: String) -> String {
        let title = folder.split(separator: "/").joined(separator: " › ")
        return vault.tree.item(atPath: folder)?.kind == .folder ? title : "\(title) (missing)"
    }

    // MARK: Attachments

    private var attachmentLocation: Binding<AttachmentLocation> {
        Binding {
            attachmentChoice ?? AttachmentLocation(settings.current.attachmentFolderPath)
        } set: { location in
            switch location {
            case .vaultFolder:
                attachmentChoice = nil
                settings[\.attachmentFolderPath].wrappedValue = "/"
            case .currentFolder:
                attachmentChoice = nil
                settings[\.attachmentFolderPath].wrappedValue = "./"
            case .folder, .subfolder:
                // Written once the folder or name is typed.
                attachmentChoice = location
            }
        }
    }

    // MARK: Excluded files

    /// Adds to the list in `app.json` as it is now, so a filter added there since the window read it stays.
    private func addFilter() {
        let filter = newFilter.trimmingCharacters(in: .whitespaces)
        guard !filter.isEmpty else { return }
        newFilter = ""
        vault.changeSettings { settings in
            if !settings.userIgnoreFilters.contains(filter) {
                settings.userIgnoreFilters.append(filter)
            }
        }
    }
}

/// Who opens `obsidian://` links on this Mac. It needs no vault, so the Settings window shows it without one too.
struct ObsidianLinksSection: View {
    @Bindable var links: ObsidianLinks
    @State private var linkError: String?

    var body: some View {
        Section("obsidian:// Links") {
            LabeledContent("Opened by") {
                Text(links.opensObsidianLinks ? "Obsidian Swift" : links.obsidianApp == nil ? "No app" : "Obsidian")
            }
            if !links.claimsObsidianScheme {
                Text("This build opens obsidian-swift:// links only.")
                    .foregroundStyle(.secondary)
            }
            HStack {
                Button("Open obsidian:// Links in Obsidian Swift") {
                    change { try await links.openObsidianLinksHere() }
                }
                .disabled(!links.claimsObsidianScheme || links.opensObsidianLinks)
                Button("Give Them Back to Obsidian") {
                    change { try await links.giveObsidianLinksBack() }
                }
                .disabled(!links.opensObsidianLinks)
            }
            // On the row, since a modifier on the section would apply to each of its rows.
            .alert(
                "Couldn't Change Which App Opens obsidian:// Links",
                isPresented: Binding(get: { linkError != nil }, set: { if !$0 { linkError = nil } }),
                presenting: linkError
            ) { _ in
                Button("OK") {}
            } message: { message in
                Text(message)
            }
            Toggle(isOn: $links.allowsCallbacks) {
                Text("Allow URI callbacks")
                Text("Let links open the x-success and x-error addresses they give. This Mac keeps it, not the vault.")
            }
        }
    }

    private func change(_ action: @escaping () async throws -> Void) {
        Task {
            do {
                try await action()
            } catch {
                linkError = error.localizedDescription
            }
        }
    }
}

/// The choices Obsidian offers for Default location for new attachments, read from `attachmentFolderPath`.
enum AttachmentLocation: CaseIterable {
    /// `/`
    case vaultFolder
    /// A folder path from the vault folder.
    case folder
    /// `./`
    case currentFolder
    /// `./name`
    case subfolder

    init(_ setting: String) {
        let setting = setting.trimmingCharacters(in: .whitespaces)
        if setting.isEmpty || setting == "/" {
            self = .vaultFolder
        } else if setting == "./" || setting == "." {
            self = .currentFolder
        } else if setting.hasPrefix("./") {
            self = .subfolder
        } else {
            self = .folder
        }
    }

    var title: String {
        switch self {
        case .vaultFolder: "Vault Folder"
        case .folder: "In the Folder Specified Below"
        case .currentFolder: "Same Folder as Current File"
        case .subfolder: "In Subfolder Under Current Folder"
        }
    }

    static func folderValue(_ setting: String) -> String {
        AttachmentLocation(setting) == .folder ? setting : ""
    }

    static func subfolderValue(_ setting: String) -> String {
        AttachmentLocation(setting) == .subfolder ? String(setting.dropFirst(2)) : ""
    }
}

extension Binding where Value == Bool? {
    /// A plain toggle for an optional setting, where nil reads as `value` and nothing is written until it changes.
    func replacingNil(with value: Bool) -> Binding<Bool> {
        Binding<Bool> { wrappedValue ?? value } set: { wrappedValue = $0 }
    }
}
