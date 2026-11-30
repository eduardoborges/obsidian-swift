import SwiftUI
import VaultKit

/// A list view, as in Obsidian 1.10: one line per file, with a bullet, a number or no marker, split into the view's
/// groups. A line shows the file's values that aren't empty, joined by the view's separator, or with the first one on
/// the line and the others indented under it.
struct BaseListView: View {
    let table: BaseTable
    let document: BaseDocument
    let vault: VaultModel

    var body: some View {
        let content = VStack(alignment: .leading, spacing: 2) {
            if let groups = table.filledGroups {
                ForEach(groups) { group in
                    let isCollapsed = document.foldedGroups.contains(group.id)
                    GroupHeader(group: group, isCollapsed: isCollapsed, vault: vault) {
                        if isCollapsed { document.foldedGroups.remove(group.id) } else { document.foldedGroups.insert(group.id) }
                    }
                    if !isCollapsed {
                        items(group.rows)
                    }
                }
            } else {
                items(table.rows)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20)
        .padding(.vertical, document.isEmbedded ? 10 : 14)
        if document.isEmbedded {
            content
        } else {
            ScrollView { content }
        }
    }

    private func items(_ rows: [BaseTable.Row]) -> some View {
        let layout = document.currentView?.layout ?? .init()
        return ForEach(layout.listItems(rows)) { item in
            BaseListRow(item: item, layout: layout, table: table, document: document, vault: vault)
        }
    }
}

/// One line of a list view. A click, or Return once it has the keyboard, opens the note.
private struct BaseListRow: View {
    let item: BaseListItem
    let layout: BaseFile.View.Layout
    let table: BaseTable
    let document: BaseDocument
    let vault: VaultModel
    @State private var isHovered = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            marker
            if layout.indentsProperties {
                VStack(alignment: .leading, spacing: 2) {
                    value(item.cells[0])
                    ForEach(item.cells.dropFirst(), id: \.self) { index in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("–")
                                .foregroundStyle(.secondary)
                                .accessibilityHidden(true)
                            value(index)
                        }
                    }
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    ForEach(Array(item.cells.enumerated()), id: \.element) { position, index in
                        if position > 0 {
                            Text(layout.listSeparator)
                                .foregroundStyle(.secondary)
                        }
                        value(index)
                    }
                }
                .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 5).fill(isHovered ? Color.primary.opacity(0.06) : .clear))
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .onTapGesture { open() }
        .focusable()
        .onKeyPress(.return) {
            open()
            return .handled
        }
        .help("Open \(item.row.item.name)")
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Opens the note")
        .accessibilityAction { open() }
    }

    @ViewBuilder private var marker: some View {
        switch layout.markers {
        case .bullet:
            Text("•")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        case .number:
            Text("\(item.number).")
                .monospacedDigit()
                .foregroundStyle(.secondary)
        case .none:
            EmptyView()
        }
    }

    private func value(_ index: Int) -> some View {
        BaseRowValue(row: item.row, index: index, table: table, document: document, vault: vault)
    }

    private func open() {
        vault.reveal(item.row.item)
    }
}
