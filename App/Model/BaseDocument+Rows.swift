import Foundation
import VaultKit

/// Adding rows from the table: the New row at the end of the table or a group.
extension BaseDocument {
    /// Whether the table offers its New row: wherever the toolbar, with its New, shows.
    var canAddRows: Bool { canChangeBase }

    /// Whether each group has its own New row, which gives the note the group's value: when the view groups by a
    /// note property or by folder. Under a formula or another file field, one New row ends the table.
    var canAddRowsInGroups: Bool {
        guard let property = currentView?.groupBy?.property else { return false }
        switch BaseKanban.grouping(of: property) {
        case .property, .folder: return true
        case .none, .readOnly: return false
        }
    }

    /// Starts editing the row the New row made, on its first cell that takes typing, or selects its name when none
    /// does. A row the filters leave out stays waiting, since the next load may bring it in.
    func editNewRow() {
        guard let path = rowToEdit, let table, table.rows.contains(where: { $0.item.path == path }) else { return }
        rowToEdit = nil
        let cells = table.columns.map { Cell(path: path, key: $0.key) }
        if let cell = cells.first(where: { isEditable($0) && columnTypes[$0.key] != .checkbox }) {
            select(cell)
            beginEditing(cell)
        } else if let cell = cells.first {
            select(cell)
        }
    }
}
