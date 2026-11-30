import SwiftUI
import VaultKit

/// What the inspector on the right shows, one of Obsidian's side panes at a time.
enum InspectorPane: String, CaseIterable, Identifiable {
    case backlinks, outgoingLinks, outline

    var id: Self { self }

    var title: String {
        switch self {
        case .backlinks: "Backlinks"
        case .outgoingLinks: "Outgoing Links"
        case .outline: "Outline"
        }
    }

    var systemImage: String {
        switch self {
        case .backlinks: "link"
        case .outgoingLinks: "arrow.up.forward.square"
        case .outline: "list.bullet.indent"
        }
    }

    /// With ⌃⌘, in the View menu.
    var shortcut: KeyEquivalent {
        switch self {
        case .backlinks: "1"
        case .outgoingLinks: "2"
        case .outline: "3"
        }
    }
}

/// The inspector: a picker for the pane at the top, and the pane under it.
struct SidePanes: View {
    @Bindable var vault: VaultModel

    var body: some View {
        VStack(spacing: 0) {
            Picker("Pane", selection: $vault.inspectorPane) {
                ForEach(InspectorPane.allCases) { pane in
                    Label(pane.title, systemImage: pane.systemImage)
                        .labelStyle(.iconOnly)
                        .help(pane.title)
                        .tag(pane)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            pane
                .frame(maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private var pane: some View {
        switch vault.inspectorPane {
        case .backlinks:
            BacklinksInspector(vault: vault)
        case .outgoingLinks:
            OutgoingLinksPane(vault: vault)
        case .outline:
            OutlinePane(vault: vault)
        }
    }
}
