import SwiftUI
import VaultKit

/// A kanban view, as in Obsidian 1.14: a column per group of the view's `groupBy` and a card per file. Under a note
/// property or `file.folder`, a card dragged to another column takes that column's value or moves to its folder, a
/// column's New makes a note there, and dragging a column's header onto another moves the column, which writes
/// `groupOrder`. Each card's and each column's context menu, the Base menu and VoiceOver's actions do the same.
struct BaseKanbanView: View {
    let board: BaseKanban
    let table: BaseTable
    let document: BaseDocument
    let vault: VaultModel
    @FocusState private var focusedCard: String?
    /// The column a dragged card or header is over.
    @State private var dropTarget: String?
    @State private var scrollerStyle = NSScroller.preferredScrollerStyle

    /// These mark the dragged text as a card or a column, so a column ignores other text dropped on it.
    static let cardPrefix = "obsidian-swift-kanban-card:"
    static let columnPrefix = "obsidian-swift-kanban-column:"

    var body: some View {
        if board.grouping == .none {
            ContentUnavailableView {
                Label("No Grouping", systemImage: BaseViewKind.kanban.symbol)
            } description: {
                Text("A kanban view needs a property to group by. Each of its values gets a column.")
            } actions: {
                if document.canChangeBase {
                    Button("Choose Property…") { document.openPanel = .group }
                }
            }
            .frame(maxWidth: .infinity, minHeight: document.isEmbedded ? 160 : nil)
        } else if document.isEmbedded {
            // An embed is as tall as its longest column, plus the scroll bar when the columns overflow. The note around
            // it scrolls.
            lanes
                .fixedSize(horizontal: false, vertical: true)
                // A scroll bar made while the system switches between overlay and legacy scroll bars, as it can at
                // launch, may draw as a dot in the embed's corner. A new scroll view draws a whole one.
                .id(scrollerStyle)
                .onReceive(NotificationCenter.default.publisher(for: NSScroller.preferredScrollerStyleDidChangeNotification)) { _ in
                    scrollerStyle = NSScroller.preferredScrollerStyle
                }
        } else {
            lanes
        }
    }

    private var lanes: some View {
        ScrollView(document.isEmbedded ? .horizontal : [.horizontal, .vertical]) {
            HStack(alignment: .top, spacing: 12) {
                ForEach(Array(board.columns.enumerated()), id: \.element.id) { index, column in
                    KanbanColumnView(
                        column: column, index: index, board: board, table: table, document: document, vault: vault,
                        focusedCard: $focusedCard, dropTarget: $dropTarget
                    )
                }
            }
            .padding(16)
        }
        // Base › Move Card to Column moves the card with the keyboard.
        .onChange(of: focusedCard) { _, path in document.focusedCard = path }
    }
}

private struct KanbanColumnView: View {
    let column: BaseKanban.Column
    let index: Int
    let board: BaseKanban
    let table: BaseTable
    let document: BaseDocument
    let vault: VaultModel
    var focusedCard: FocusState<String?>.Binding
    @Binding var dropTarget: String?
    @State private var width: CGFloat = 0

    private var name: String { BaseDocument.columnName(column) }

    var body: some View {
        let layout = document.currentView?.layout ?? .init()
        VStack(alignment: .leading, spacing: 8) {
            header
            ForEach(column.rows) { row in
                card(row, layout: layout)
            }
            if column.rows.isEmpty {
                Text("No notes")
                    .font(.callout)
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            if document.canCreateInColumns {
                Button("New", systemImage: "plus") { document.createNote(inColumn: column.id) }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .help("New note in \(name)")
                    .accessibilityLabel("New note in \(name)")
            }
        }
        .padding(10)
        .frame(width: CGFloat(layout.kanbanColumnWidth), alignment: .top)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(dropTarget == column.id ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.04))
        )
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .dropDestination(for: String.self) { items, location in
            drop(items, at: location)
        } isTargeted: { isTargeted in
            if isTargeted {
                dropTarget = column.id
            } else if dropTarget == column.id {
                dropTarget = nil
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Column \(name), \(column.rows.count == 1 ? "1 card" : "\(column.rows.count) cards")")
    }

    @ViewBuilder private var header: some View {
        let content = HStack(spacing: 6) {
            if column.value.isEmpty {
                Text("None")
                    .foregroundStyle(.secondary)
            } else {
                BaseValueView(value: column.value, vault: vault)
                    .fontWeight(.semibold)
            }
            Text("\(column.rows.count)")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .monospacedDigit()
            Spacer(minLength: 0)
            if board.canEdit {
                Menu {
                    KanbanColumnActions(column: column, index: index, count: board.columns.count, document: document)
                } label: {
                    Image(systemName: "ellipsis")
                }
                .menuStyle(.button)
                .buttonStyle(.borderless)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Column Actions")
                .accessibilityLabel("Actions for column \(name)")
            }
        }
        .lineLimit(1)
        .padding(.horizontal, 4)
        .frame(minHeight: 22)
        .contentShape(Rectangle())
        .contextMenu {
            if board.canEdit {
                KanbanColumnActions(column: column, index: index, count: board.columns.count, document: document)
            }
        }
        if document.canMoveBoardColumns {
            content
                .draggable(BaseKanbanView.columnPrefix + column.id) { dragPreview(name) }
                .help("Drag to move the column")
        } else {
            content
        }
    }

    @ViewBuilder private func card(_ row: BaseTable.Row, layout: BaseFile.View.Layout) -> some View {
        let destinations = document.destinations(forCard: row.item.path)
        let card = BaseCardView(
            row: row, table: table, layout: layout, coverRatio: layout.coverAspectRatio(forType: "kanban"), document: document, vault: vault
        )
        .focused(focusedCard, equals: row.item.path)
        .contextMenu {
            Button("Open") { vault.reveal(row.item) }
            Menu("Move to Column") {
                ForEach(destinations) { column in
                    Button(BaseDocument.columnName(column)) { document.moveCard(row.item.path, toColumn: column.id) }
                }
            }
            .disabled(destinations.isEmpty)
        }
        .accessibilityActions {
            ForEach(destinations) { column in
                Button("Move to \(BaseDocument.columnName(column))") { document.moveCard(row.item.path, toColumn: column.id) }
            }
        }
        if destinations.isEmpty {
            card
        } else {
            card.draggable(BaseKanbanView.cardPrefix + row.item.path) { dragPreview(row.item.name) }
        }
    }

    private func dragPreview(_ title: String) -> some View {
        Text(title)
            .font(.callout.weight(.medium))
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(.regularMaterial, in: .rect(cornerRadius: 8))
    }

    /// A card dropped here moves to this column. A header dropped on the left half of this column puts its column
    /// before this one, and on the right half after it.
    private func drop(_ items: [String], at location: CGPoint) -> Bool {
        guard let item = items.first else { return false }
        if item.hasPrefix(BaseKanbanView.cardPrefix) {
            return document.moveCard(String(item.dropFirst(BaseKanbanView.cardPrefix.count)), toColumn: column.id)
        }
        if item.hasPrefix(BaseKanbanView.columnPrefix) {
            let id = String(item.dropFirst(BaseKanbanView.columnPrefix.count))
            return document.moveBoardColumn(id, beside: column.id, after: location.x > width / 2)
        }
        return false
    }
}

/// What a column's menu does, in its header and under Base › Kanban Columns.
struct KanbanColumnActions: View {
    let column: BaseKanban.Column
    let index: Int
    let count: Int
    let document: BaseDocument

    var body: some View {
        Button("New Note in Column") { document.createNote(inColumn: column.id) }
            .disabled(!document.canCreateInColumns)
        Divider()
        Button("Move Column Left") { document.moveBoardColumn(from: index, to: index - 1) }
            .disabled(!document.canMoveBoardColumns || index == 0)
        Button("Move Column Right") { document.moveBoardColumn(from: index, to: index + 1) }
            .disabled(!document.canMoveBoardColumns || index == count - 1)
        // An embed can't write its base, which is where a hidden column is kept.
        Button("Hide Column") { document.hideBoardColumn(at: index) }
            .disabled(!document.canHideBoardColumns)
    }
}
