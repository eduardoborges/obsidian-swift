import SwiftUI
import VaultKit

/// The file explorer's options: the sort order, opening and closing every folder, and following the open file.
struct ExplorerOptionsMenuItems: View {
    @Bindable var vault: VaultModel

    var body: some View {
        Picker("Sort By", selection: $vault.sortOrder) {
            ForEach(ExplorerSortOrder.allCases, id: \.self) { order in
                Text(order.title).tag(order)
            }
        }
        .pickerStyle(.inline)
        Divider()
        Button("Expand All Folders") { vault.expandAllFolders() }
        Button("Collapse All Folders") { vault.collapseAllFolders() }
            .disabled(vault.expandedFolders.isEmpty)
        Divider()
        Button("Reveal Open File") { vault.revealActiveFile() }
            .disabled(vault.selectedItem == nil)
        Toggle("Auto-Reveal Open File", isOn: $vault.autoRevealsActiveFile)
    }
}
