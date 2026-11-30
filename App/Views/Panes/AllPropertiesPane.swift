import SwiftUI
import VaultKit

/// Obsidian's All properties pane: every property the vault's notes use, with its type and the number of notes that
/// have it. A click searches the vault for the notes with the property.
struct AllPropertiesPane: View {
    let vault: VaultModel
    static let orderKey = "propertiesPaneOrder"
    @AppStorage(orderKey) private var order = PaneSortOrder.frequency
    @State private var properties: [PropertyUsage]?
    @State private var selection: PropertyUsage.ID?

    private struct Refresh: Hashable {
        let generation: Int
        let order: PaneSortOrder
    }

    var body: some View {
        List(selection: $selection) {
            if let properties {
                ForEach(properties) { property in
                    Button {
                        vault.searchRequest = property.searchQuery
                    } label: {
                        CountedLabel(
                            title: property.name, systemImage: PropertySymbol.name(for: property.type),
                            count: property.noteCount, unit: "note", status: property.type.title
                        )
                    }
                    .buttonStyle(.plain)
                    .help("Search for notes with “\(property.name)”, a \(property.type.title.lowercased()) property")
                    .tag(property.id)
                }
            } else {
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity)
            }
        }
        .listStyle(.sidebar)
        .overlay {
            if properties?.isEmpty == true {
                ContentUnavailableView("No Properties", systemImage: "list.bullet.rectangle", description: Text("Properties in a note's frontmatter show up here."))
            }
        }
        .safeAreaInset(edge: .bottom) {
            HStack {
                Spacer()
                Menu("Sort Properties", systemImage: "arrow.up.arrow.down") {
                    PaneSortPicker(order: $order)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .labelStyle(.iconOnly)
                .help("Sort properties by name or by how many notes have them")
            }
            .padding(8)
        }
        .contextMenu(forSelectionType: PropertyUsage.ID.self) { ids in
            if let property = ids.first.flatMap(property(withID:)) {
                Button("Search for “\(property.name)”") { vault.searchRequest = property.searchQuery }
            }
        } primaryAction: { ids in
            if let property = ids.first.flatMap(property(withID:)) {
                vault.searchRequest = property.searchQuery
            }
        }
        .focusedValue(\.openSelectedRow, selection.flatMap(property(withID:)).map { property in
            SelectedRowAction(row: property.id, title: "Search for “\(property.name)”") { vault.searchRequest = property.searchQuery }
        })
        .task(id: Refresh(generation: vault.indexGeneration, order: order)) {
            // `types.json` changes when a type is picked in a note, which the index doesn't see.
            let declared = vault.root.map(PropertyType.declared(inVault:)) ?? [:]
            properties = await vault.index.propertyUsage(declared: declared, order: order)
        }
    }

    private func property(withID id: PropertyUsage.ID) -> PropertyUsage? {
        properties?.first { $0.id == id }
    }
}
