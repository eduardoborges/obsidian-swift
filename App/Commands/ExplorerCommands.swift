import SwiftUI
import VaultKit

/// View › Sort Files By, Expand All Folders, Collapse All Folders, Reveal in Sidebar, Auto-Reveal Open File and
/// Filter Files, for the sidebar's file tree. ⇧⌘J reveals the open file, as Xcode's Reveal in Project Navigator
/// does, and ⌥⌘J filters, as Xcode's Filter in Navigator does.
struct ExplorerCommands: Commands {
    @Bindable var vault: VaultModel

    var body: some Commands {
        CommandGroup(after: .sidebar) {
            Section {
                Picker("Sort Files By", selection: $vault.sortOrder) {
                    ForEach(ExplorerSortOrder.allCases, id: \.self) { order in
                        Text(order.title).tag(order)
                    }
                }
                .disabled(vault.root == nil)
                Button("Expand All Folders") { vault.expandAllFolders() }
                    .disabled(vault.root == nil)
                Button("Collapse All Folders") { vault.collapseAllFolders() }
                    .disabled(vault.expandedFolders.isEmpty)
                Button("Reveal in Sidebar") { vault.revealActiveFile() }
                    .keyboardShortcut("j", modifiers: [.command, .shift])
                    .disabled(vault.selectedItem == nil || vault.isShowingQuickOpen)
                Toggle("Auto-Reveal Open File", isOn: $vault.autoRevealsActiveFile)
                    .disabled(vault.root == nil)
                Button("Filter Files") { vault.isFocusingExplorerFilter = true }
                    .keyboardShortcut("j", modifiers: [.command, .option])
                    .disabled(vault.root == nil || vault.isShowingQuickOpen)
            }
        }
    }
}
