import AppKit
import VaultKit

/// Adding and deleting rows from the table: the New row at the end of the table or a group, and Delete on a row.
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

    /// Whether the table offers Delete on its rows. A block shown inside something else, which has a header instead of
    /// the toolbar, doesn't.
    var canDeleteRows: Bool { canWriteBase }

    /// Whether the row's file can go from the table: a note, base or canvas, not the note open around an embed.
    func canDelete(_ row: BaseTable.Row) -> Bool {
        canDeleteRows && row.item.path != vault.openNote?.item.path
    }

    /// The rows Delete takes for `row`: the selected rows when `row` is one of them, or else `row` alone.
    func rowsToDelete(for row: BaseTable.Row) -> [BaseTable.Row] {
        let selected = selectedRows
        return (selected.contains { $0.id == row.id } ? selected : [row]).filter(canDelete)
    }

    /// The rows the selection spans, in the active cell's group.
    var selectedRows: [BaseTable.Row] {
        guard let selection, let table else { return [] }
        let rows = table.rows(inGroup: selection.active.group)
        return selection.rows.compactMap { rows.indices.contains($0) ? rows[$0] : nil }
    }

    /// Deletes the files of `rows` as the sidebar's Delete does, asking first when the vault says to.
    func delete(_ rows: [BaseTable.Row]) {
        let items = rows.filter(canDelete).map(\.item)
        guard !items.isEmpty else {
            NSSound.beep()
            return
        }
        leaveEditedCell()
        vault.requestDelete(items)
    }

    /// Base › Delete Rows: deletes the selected rows.
    func deleteSelectedRows() {
        delete(selectedRows)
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
