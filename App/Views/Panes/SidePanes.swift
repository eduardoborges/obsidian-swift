import SwiftUI
import VaultKit

/// What the inspector on the right shows, one of Obsidian's side panes at a time.
enum InspectorPane: String, CaseIterable, Identifiable {
    case backlinks, outgoingLinks, outline, tags, properties

    var id: Self { self }

    var title: String {
        switch self {
        case .backlinks: "Backlinks"
        case .outgoingLinks: "Outgoing Links"
        case .outline: "Outline"
        case .tags: "Tags"
        case .properties: "All Properties"
        }
    }

    var systemImage: String {
        switch self {
        case .backlinks: "link"
        case .outgoingLinks: "arrow.up.forward.square"
        case .outline: "list.bullet.indent"
        case .tags: "number"
        case .properties: "list.bullet.rectangle"
        }
    }

    /// The pane's symbol, named after the pane for VoiceOver. A segment reads out its image's description, which
    /// for a plain SF Symbol is the symbol's own, like “link”, and a `Label`'s title doesn't reach it.
    var icon: Image {
        NSImage(systemSymbolName: systemImage, accessibilityDescription: title).map(Image.init(nsImage:))
            ?? Image(systemName: systemImage)
    }

    /// With ⌃⌘, in the View menu.
    var shortcut: KeyEquivalent {
        switch self {
        case .backlinks: "1"
        case .outgoingLinks: "2"
        case .outline: "3"
        case .tags: "4"
        case .properties: "5"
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
                    pane.icon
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
        case .tags:
            TagsPane(vault: vault)
        case .properties:
            AllPropertiesPane(vault: vault)
        }
    }
}
