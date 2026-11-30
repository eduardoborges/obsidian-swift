import SwiftUI
import VaultKit

/// The view on screen in its own layout, in a base's window or in an embed. Map views and types this app doesn't
/// know show as a table.
struct BaseLayoutContent: View {
    let table: BaseTable
    let document: BaseDocument
    let vault: VaultModel

    var body: some View {
        switch document.layoutKind {
        case .cards: BaseCardsView(table: table, document: document, vault: vault)
        case .list: BaseListView(table: table, document: document, vault: vault)
        case .kanban:
            if let board = document.kanban {
                BaseKanbanView(board: board, table: table, document: document, vault: vault)
            }
        case .table: BaseTableView(table: table, document: document, vault: vault)
        }
    }
}
