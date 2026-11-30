import SwiftUI
import VaultKit

/// Obsidian's Tags pane: every tag in the vault with the number of notes that have it, nested tags as a tree. A
/// click searches the vault for the tag, as a click on a tag in a note does.
struct TagsPane: View {
    let vault: VaultModel
    static let orderKey = "tagsPaneOrder"
    static let showsNestedKey = "tagsPaneShowsNested"
    @AppStorage(orderKey) private var order = PaneSortOrder.frequency
    @AppStorage(showsNestedKey) private var showsNested = true
    @State private var nodes: [TagNode]?
    @State private var selection: TagNode.ID?
    /// Folded by hand, so a tag found again after an edit keeps its place.
    @State private var collapsed: Set<TagNode.ID> = []

    private struct Refresh: Hashable {
        let generation: Int
        let order: PaneSortOrder
        let showsNested: Bool
    }

    var body: some View {
        List(selection: $selection) {
            if let nodes {
                TagRows(nodes: nodes, vault: vault, collapsed: $collapsed)
            } else {
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity)
            }
        }
        .listStyle(.sidebar)
        .overlay {
            if nodes?.isEmpty == true {
                ContentUnavailableView("No Tags", systemImage: "number", description: Text("Tags written as #tag in a note, or in its tags property, show up here."))
            }
        }
        .safeAreaInset(edge: .bottom) {
            HStack {
                Spacer()
                Menu("Tag Options", systemImage: "line.3.horizontal.decrease.circle") {
                    PaneSortPicker(order: $order)
                    Toggle("Show Nested Tags", isOn: $showsNested)
                    Divider()
                    Button("Expand All") { collapsed = [] }
                        .disabled(!showsNested)
                    Button("Collapse All") { collapsed = Set(allParents(of: nodes ?? [])) }
                        .disabled(!showsNested)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .labelStyle(.iconOnly)
                .help("Sort tags, show them nested or flat, and expand or collapse them")
            }
            .padding(8)
        }
        .contextMenu(forSelectionType: TagNode.ID.self) { ids in
            if let tag = ids.first.flatMap(node(withID:))?.tag {
                Button("Search for #\(tag)") { vault.search(tag: tag) }
            }
        } primaryAction: { ids in
            if let tag = ids.first.flatMap(node(withID:))?.tag {
                vault.search(tag: tag)
            }
        }
        .focusedValue(\.expandAllTags, showsNested ? SelectedRowAction(row: "expand", title: "Expand All") { collapsed = [] } : nil)
        .focusedValue(\.collapseAllTags, showsNested ? SelectedRowAction(row: "collapse", title: "Collapse All") {
            collapsed = Set(allParents(of: nodes ?? []))
        } : nil)
        .focusedValue(\.openSelectedRow, selection.flatMap(node(withID:)).map { node in
            SelectedRowAction(row: node.id, title: "Search for #\(node.tag)") { vault.search(tag: node.tag) }
        })
        .task(id: Refresh(generation: vault.indexGeneration, order: order, showsNested: showsNested)) {
            nodes = await vault.index.tagNodes(nested: showsNested, order: order)
        }
    }

    private func node(withID id: TagNode.ID) -> TagNode? {
        func find(in nodes: [TagNode]) -> TagNode? {
            for node in nodes {
                if node.id == id { return node }
                if let found = find(in: node.children ?? []) { return found }
            }
            return nil
        }
        return find(in: nodes ?? [])
    }

    private func allParents(of nodes: [TagNode]) -> [TagNode.ID] {
        nodes.flatMap { node in node.children.map { [node.id] + allParents(of: $0) } ?? [] }
    }
}

/// The tags at one level of the tree, each with the tags nested under it.
private struct TagRows: View {
    let nodes: [TagNode]
    let vault: VaultModel
    @Binding var collapsed: Set<TagNode.ID>

    var body: some View {
        ForEach(nodes) { node in
            if let children = node.children {
                DisclosureGroup(isExpanded: expansion(of: node)) {
                    TagRows(nodes: children, vault: vault, collapsed: $collapsed)
                } label: {
                    row(node)
                }
                .tag(node.id)
            } else {
                row(node)
                    .tag(node.id)
            }
        }
    }

    private func row(_ node: TagNode) -> some View {
        Button {
            vault.search(tag: node.tag)
        } label: {
            CountedLabel(title: node.label, systemImage: "number", count: node.noteCount, unit: "note")
        }
        .buttonStyle(.plain)
        .help("Search for #\(node.tag)")
    }

    private func expansion(of node: TagNode) -> Binding<Bool> {
        Binding {
            !collapsed.contains(node.id)
        } set: { isExpanded in
            if isExpanded {
                collapsed.remove(node.id)
            } else {
                collapsed.insert(node.id)
            }
        }
    }
}

/// Obsidian's Change sort order, by name or by how many notes use each row.
struct PaneSortPicker: View {
    @Binding var order: PaneSortOrder

    var body: some View {
        Picker("Sort By", selection: $order) {
            Text("Name").tag(PaneSortOrder.name)
            Text("Frequency").tag(PaneSortOrder.frequency)
        }
        .pickerStyle(.inline)
    }
}

extension FocusedValues {
    /// Set while the Tags pane's list has focus and shows nested tags.
    @Entry var expandAllTags: SelectedRowAction?
    @Entry var collapseAllTags: SelectedRowAction?
}
