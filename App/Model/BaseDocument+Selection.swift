import Foundation
import VaultKit

/// The keyboard's place in the table and the cells selected with it, as Obsidian's table keeps them. Only a base
/// open on its own has one: in an embed the keyboard belongs to the note around it.
extension BaseDocument {
    typealias Position = BaseCellSelection.Position

    /// What a key does to the table. `BaseTableKeyboard` maps key presses to these.
    enum TableKey: Equatable {
        case move(BaseCellSelection.Move, extending: Bool)
        /// Command-A: every cell of the group.
        case selectGroup
        /// Control-Space: the selected columns, all the way down.
        case selectColumns
        /// Shift-Space: the selected rows, all the way across.
        case selectRows
        /// Return: edits the active cell, checks or unchecks a checkbox, or opens a formula's editor.
        case activate
        /// Escape: only the active cell stays selected.
        case collapse
    }

    var tableShape: BaseTableShape {
        table.map { BaseTableShape($0, folded: foldedGroups) } ?? BaseTableShape(rowCounts: [], columnCount: 0)
    }

    /// The cell the keyboard is on.
    var activeCell: Cell? {
        guard let selection, let table, let row = table.row(at: selection.active) else { return nil }
        return Cell(path: row.item.path, key: table.columns[selection.active.column].key)
    }

    var hasSelection: Bool { !isEmbedded && selection != nil }

    /// A click on a cell makes it the active one. A Shift-click selects as far as it. Moving off the cell being
    /// edited saves it, as clicking away from it does, so a date picked there isn't left unsaved.
    func select(_ position: Position, extending: Bool = false) {
        guard !isEmbedded else { return }
        if let editing, table?.position(ofRow: editing.path, column: editing.key) != position {
            leaveEditedCell()
        }
        if extending, let selection {
            self.selection = selection.extending(to: position)
        } else {
            selection = BaseCellSelection(position)
        }
    }

    /// A click on a cell makes it the active cell and starts editing it, when it can be edited and isn't a
    /// checkbox. With Shift it selects as far as the cell instead. Says whether the cell is being edited.
    @discardableResult
    func click(_ cell: Cell, at position: Position, extending: Bool) -> Bool {
        let extending = extending && hasSelection
        select(position, extending: extending)
        guard !extending, isEditable(cell), columnTypes[cell.key] != .checkbox else { return false }
        beginEditing(cell)
        return true
    }

    /// Selects cell `key` of the note at `path`, as a click on it does.
    func select(_ cell: Cell, extending: Bool = false) {
        guard let position = table?.position(ofRow: cell.path, column: cell.key) else { return }
        select(position, extending: extending)
    }

    /// Does what `key` does, and says whether it did anything, so a key that doesn't apply goes on to the
    /// window.
    @discardableResult
    func perform(_ key: TableKey) -> Bool {
        guard !isEmbedded else { return false }
        let shape = tableShape
        // As in Obsidian, the first key that moves lands on the first cell, whatever it is.
        guard let current = selection?.fitted(to: shape) else {
            guard case .move = key, let first = BaseCellSelection.first(in: shape) else { return false }
            selection = first
            return true
        }
        switch key {
        case .move(let move, let extending):
            selection = current.moving(move, extending: extending, in: shape)
        case .selectGroup:
            selection = current.selectingGroup(in: shape)
        case .selectColumns:
            selection = current.selectingColumns(in: shape)
        case .selectRows:
            selection = current.selectingRows(in: shape)
        case .collapse:
            guard !current.isSingleCell else { return false }
            selection = current.collapsed
        case .activate:
            return activate(current)
        }
        return true
    }

    /// What VoiceOver says when the selection moves: the active cell's column, note and value, or the size of the
    /// block selected.
    var selectionAnnouncement: String? {
        guard !isEmbedded, let selection, let table, let row = table.row(at: selection.active) else { return nil }
        guard selection.isSingleCell else {
            let rows = selection.rows.count, columns = selection.columns.count
            return "\(rows) \(rows == 1 ? "row" : "rows") by \(columns) \(columns == 1 ? "column" : "columns") selected"
        }
        let column = table.columns[selection.active.column]
        let value = row.cells[selection.active.column]
        let text = column.key == "file.name" ? row.item.name : value.isEmpty ? "empty" : value.editingText
        return "\(column.title), \(row.item.name): \(text)"
    }

    /// Whether Return does anything on the active cell, for Base › Edit Cell.
    var canActivateActiveCell: Bool {
        guard !isEmbedded, let selection = selection?.fitted(to: tableShape), selection.isSingleCell, let table,
              let row = table.row(at: selection.active) else { return false }
        let column = table.columns[selection.active.column]
        return column.formulaKey != nil ? canEditFormulas : isEditable(Cell(path: row.item.path, key: column.key))
    }

    /// Return on the active cell. With more than one cell selected it does nothing, as in Obsidian.
    private func activate(_ selection: BaseCellSelection) -> Bool {
        guard selection.isSingleCell, let table, let row = table.row(at: selection.active) else { return false }
        let column = table.columns[selection.active.column]
        if let formula = column.formulaKey {
            guard canEditFormulas else { return false }
            openFormulaEditor(.formula(formula))
            return true
        }
        let cell = Cell(path: row.item.path, key: column.key)
        guard isEditable(cell) else { return false }
        if columnTypes[column.key] == .checkbox {
            toggle(cell)
        } else {
            beginEditing(cell)
        }
        return true
    }
}

// MARK: Clipboard

extension BaseDocument {
    /// The last cells copied from any base's table. A paste of the same text writes the values copied, as Obsidian
    /// does with what its table puts on the clipboard.
    private(set) static var lastCopy: BaseCellCopy?

    /// Copies the selected cells as Obsidian does: tab-separated values without the column titles, and a Markdown
    /// table with them.
    func copySelectedCells() -> BaseCellCopy? {
        guard hasSelection, let selection, let table else { return nil }
        let copy = table.copying(selection)
        Self.lastCopy = copy
        return copy
    }

    /// Pastes `text` on the selection as Obsidian does: a table of values from the selection's top left, or one
    /// value into every selected cell. The cells it covers become the selection, and Undo takes it back.
    func paste(_ text: String) {
        guard hasSelection, let selection, let table else { return }
        let clipboard = BaseCellClipboard(text: text, onRows: selection.rows.count, copy: Self.lastCopy)
        guard !clipboard.isEmpty else { return }
        let paste = table.pasting(clipboard, on: selection, types: columnTypes, canWrite: canWrite)
        self.selection = paste.selection
        guard paste.reachesWritableCell else {
            editError = "Only note properties can be pasted into. Formula and file columns are worked out by the base."
            return
        }
        write(paste.writes.map { (Cell(path: $0.path, key: $0.key), $0.value) }, actionName: "Paste")
        if editError == nil, let problem = paste.problems.first {
            editError = paste.problems.count == 1 ? "A cell wasn't pasted: \(problem)" : "\(paste.problems.count) cells weren't pasted. \(problem)"
        }
    }

    /// Empties the note properties among the selected cells, as Delete does in Obsidian. Undo takes it back.
    func clearSelectedCells() {
        guard hasSelection, let selection, let table else { return }
        let writes = table.clearing(selection, canWrite: canWrite)
        write(writes.map { (Cell(path: $0.path, key: $0.key), $0.value) }, actionName: "Clear Cells")
    }
}

