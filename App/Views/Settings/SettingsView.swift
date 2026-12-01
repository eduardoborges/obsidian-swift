import SwiftUI
import VaultKit

enum SettingsTab: String {
    case editor, filesAndLinks, appearance
}

/// Obsidian Swift › Settings… (⌘,): the open vault's Editor and Files and links settings, which Obsidian keeps
/// in `.obsidian/app.json` and Obsidian.app reads too. Each control writes its own key as soon as it changes.
/// The Appearance tab's font size stays on this Mac.
struct SettingsView: View {
    let vault: VaultModel
    let links: ObsidianLinks
    /// The tab shown last, as the Settings window reopens on it.
    @AppStorage("settingsTab") private var tab = SettingsTab.editor

    var body: some View {
        Group {
            if vault.root == nil {
                // Who opens obsidian:// links belongs to this Mac, so it stays changeable without a vault.
                Form {
                    Section {
                        ContentUnavailableView {
                            Label("No Vault Open", systemImage: "books.vertical")
                        } description: {
                            Text("The editor and file settings belong to a vault. Open one to change them.")
                        } actions: {
                            Button("Open Vault…") { vault.isChoosingVault = true }
                        }
                    }
                    ObsidianLinksSection(links: links)
                }
                .formStyle(.grouped)
                .frame(width: 560, height: 460)
            } else {
                TabView(selection: $tab) {
                    Tab("Editor", systemImage: "pencil.and.list.clipboard", value: .editor) {
                        EditorSettingsTab(settings: SettingBindings(vault: vault))
                    }
                    Tab("Files and Links", systemImage: "folder", value: .filesAndLinks) {
                        FilesAndLinksSettingsTab(settings: SettingBindings(vault: vault), vault: vault, links: links)
                    }
                    Tab("Appearance", systemImage: "textformat.size", value: .appearance) {
                        AppearanceSettingsTab(vault: vault)
                    }
                }
                .frame(width: 560)
                .frame(minHeight: 460, maxHeight: 760)
            }
        }
        .alert(
            "Couldn't Change the Setting",
            isPresented: Binding(get: { vault.settingsError != nil }, set: { if !$0 { vault.settingsError = nil } }),
            presenting: vault.settingsError
        ) { _ in
            Button("OK") {}
        } message: { message in
            Text(message)
        }
    }
}

/// Bindings to the open vault's `app.json` settings. Setting one writes only its key.
struct SettingBindings {
    let vault: VaultModel

    var current: AppSettings { vault.config.app }

    subscript<Value>(_ keyPath: WritableKeyPath<AppSettings, Value>) -> Binding<Value> {
        Binding {
            vault.config.app[keyPath: keyPath]
        } set: { value in
            vault.changeSettings { $0[keyPath: keyPath] = value }
        }
    }
}

/// The second line under a setting's name, for a setting this app doesn't apply yet. Obsidian.app reads it from
/// the same file, so it can still be changed here.
struct ObsidianOnlyNote: View {
    var body: some View {
        Text("Obsidian applies this. Obsidian Swift doesn't yet.")
    }
}

/// A text setting written when you press Return or leave the field, not on every keystroke.
struct SettingTextField: View {
    let title: String
    let prompt: String
    let value: String
    let commit: (String) -> Void
    @State private var draft = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        TextField(title, text: $draft, prompt: Text(prompt))
            .focused($isFocused)
            .onSubmit { save() }
            .onChange(of: isFocused) {
                if !isFocused { save() }
            }
            .onChange(of: value, initial: true) {
                if !isFocused { draft = value }
            }
    }

    private func save() {
        let trimmed = draft.trimmingCharacters(in: .whitespaces)
        if trimmed != value {
            commit(trimmed)
        }
    }
}
