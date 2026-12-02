import SwiftUI

@main
struct ObsidianSwiftApp: App {
    @State private var vault = VaultModel()

    var body: some Scene {
        Window("Obsidian Swift", id: "main") {
            ContentView(vault: vault)
                .task { vault.start() }
                .onOpenURL { vault.openIncoming($0) }
        }
        .defaultSize(width: 1240, height: 800)
        .commands {
            // SDKs before macOS 27 take at most ten commands per block, so the list is split up.
            Group {
                VaultCommands(vault: vault)
                PasteCommands(vault: vault)
                PaneCommands(vault: vault)
                OutlineCommands()
                GoCommands(vault: vault)
                FileCommands(vault: vault)
                ExplorerCommands(vault: vault)
                CoreNoteCommands(vault: vault)
                TemplateCommands(vault: vault)
                BaseCommands(vault: vault)
            }
            Group {
                BacklinksCommands()
                SearchCommands(vault: vault)
                EmbedCommands()
                CanvasCommands(vault: vault)
                PropertyCommands()
                FoldCommands()
                PDFCommands()
                AttachmentCommands(vault: vault)
                URICommands(vault: vault, links: ObsidianLinks.shared)
                FormatCommands(vault: vault)
            }
            Group {
                TableCommands(vault: vault)
                CommandPaletteCommands(vault: vault)
                BlockCommands(vault: vault)
            }
        }

        Settings {
            SettingsView(vault: vault, links: ObsidianLinks.shared)
        }
    }
}

private struct VaultCommands: Commands {
    @Bindable var vault: VaultModel

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Note") { vault.createNote() }
                .keyboardShortcut("n")
                .disabled(vault.root == nil)
            Button("Quick Open…") { vault.isShowingQuickOpen = true }
                .keyboardShortcut("o")
                .disabled(vault.root == nil)
            Button("Open Vault…") { vault.isChoosingVault = true }
                .keyboardShortcut("o", modifiers: [.command, .shift])
        }

        CommandGroup(replacing: .saveItem) {
            Button("Save") { vault.openNote?.saveIfNeeded() }
                .keyboardShortcut("s")
                .disabled(vault.openNote == nil)
        }

        CommandGroup(before: .sidebar) {
            Button(vault.mode == .editing ? "Reading View" : "Editing View") { vault.toggleMode() }
                .keyboardShortcut("e")
                .disabled(vault.openNote == nil)
            Toggle(
                vault.openBase == nil ? "Show Markdown Source" : "Show Base Source",
                isOn: vault.openBase == nil ? $vault.showsMarkdownSource : $vault.showsBaseSource
            )
                .keyboardShortcut("e", modifiers: [.command, .shift])
                .disabled((vault.openNote == nil || vault.mode != .editing) && vault.openBase == nil)
            Button(vault.isShowingBacklinks ? "Hide Inspector" : "Show Inspector") { vault.isShowingBacklinks.toggle() }
                .keyboardShortcut("i", modifiers: [.command, .option])
                .disabled(vault.root == nil)
            Divider()
        }
    }
}
