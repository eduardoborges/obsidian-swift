import Foundation

/// A base's table as the keyboard sees it: how many rows each group shows, and how many columns there are. A
/// folded group shows none, and a table without groups is one group.
public struct BaseTableShape: Equatable, Sendable {
    public var rowCounts: [Int]
    public var columnCount: Int

    public init(rowCounts: [Int], columnCount: Int) {
        self.rowCounts = rowCounts
        self.columnCount = columnCount
    }

    /// The shape of `table` with the groups `folded` names shut, by `BaseTable.Group.id`.
    public init(_ table: BaseTable, folded: Set<String> = []) {
        rowCounts = table.groups.map { groups in groups.map { folded.contains($0.id) ? 0 : $0.rows.count } } ?? [table.rows.count]
        columnCount = table.columns.count
    }

    var hasCells: Bool { columnCount > 0 && rowCounts.contains { $0 > 0 } }

    /// The nearest group after `group` that shows rows.
    func group(after group: Int) -> Int? {
        rowCounts.indices.first { $0 > group && rowCounts[$0] > 0 }
    }

    /// The nearest group before `group` that shows rows.
    func group(before group: Int) -> Int? {
        rowCounts.indices.last { $0 < group && rowCounts[$0] > 0 }
    }
}

/// The cell the keyboard is on in a base's table, and the block of cells selected with it, as Obsidian's table
/// keeps them. The block is always in the active cell's group and holds the active cell.
public struct BaseCellSelection: Equatable, Sendable {
    public struct Position: Hashable, Sendable {
        public var group: Int
        public var row: Int
        public var column: Int

        public init(group: Int = 0, row: Int, column: Int) {
            self.group = group
            self.row = row
            self.column = column
        }
    }

    public enum Move: Equatable, Sendable {
        case left, right, up, down
        /// The first or last column, as Home and End do.
        case firstColumn, lastColumn
        /// The first or last row of the group.
        case firstRow, lastRow
        /// A number of rows up or down, as Page Up and Page Down go.
        case pageUp(Int), pageDown(Int)
        /// The next or previous cell in reading order, on to the next row and the next group, as Tab and
        /// Shift-Tab go.
        case next, previous
    }

    /// Where the keyboard is: the cell Return edits.
    public private(set) var active: Position
    /// The selected rows and columns, in the active cell's group.
    public private(set) var rows: ClosedRange<Int>
    public private(set) var columns: ClosedRange<Int>

    public init(_ active: Position) {
        self.init(active: active, rows: active.row...active.row, columns: active.column...active.column)
    }

    init(active: Position, rows: ClosedRange<Int>, columns: ClosedRange<Int>) {
        self.active = active
        self.rows = rows
        self.columns = columns
    }

    /// The first cell of the first group that shows rows, where the keyboard starts in Obsidian.
    public static func first(in shape: BaseTableShape) -> BaseCellSelection? {
        guard shape.hasCells, let group = shape.rowCounts.firstIndex(where: { $0 > 0 }) else { return nil }
        return BaseCellSelection(Position(group: group, row: 0, column: 0))
    }

    public var isSingleCell: Bool { rows.count == 1 && columns.count == 1 }

    public func contains(_ position: Position) -> Bool {
        position.group == active.group && rows.contains(position.row) && columns.contains(position.column)
    }

    /// Where `move` takes the keyboard. On its own a move selects only the cell it lands on. With `extending`, as
    /// with Shift, the selection grows or shrinks along with it and stays in its group. Tab and Shift-Tab always
    /// select one cell.
    public func moving(_ move: Move, extending: Bool = false, in shape: BaseTableShape) -> BaseCellSelection {
        guard let current = fitted(to: shape) else { return self }
        let extending = extending && move != .next && move != .previous
        let target = current.target(of: move, crossingGroups: !extending, in: shape)
        return extending ? current.extending(to: target) : BaseCellSelection(target)
    }

    /// The selection a Shift-click on `position` makes: as far as `position`, which becomes the active cell. A
    /// click in another group selects only that cell.
    public func extending(to position: Position) -> BaseCellSelection {
        guard position.group == active.group else { return BaseCellSelection(position) }
        // Obsidian's rule: the block takes in the new cell, and the edge the active cell was on follows it back
        // when it moves inward, so Shift-Down then Shift-Up ends where it started.
        var top = min(rows.lowerBound, position.row)
        var bottom = max(rows.upperBound, position.row)
        var start = min(columns.lowerBound, position.column)
        var end = max(columns.upperBound, position.column)
        if active.row == rows.lowerBound, position.row > rows.lowerBound, position.row <= rows.upperBound { top = position.row }
        if active.row == rows.upperBound, position.row < rows.upperBound, position.row >= rows.lowerBound { bottom = position.row }
        if active.column == columns.lowerBound, position.column > columns.lowerBound, position.column <= columns.upperBound {
            start = position.column
        }
        if active.column == columns.upperBound, position.column < columns.upperBound, position.column >= columns.lowerBound {
            end = position.column
        }
        return BaseCellSelection(active: position, rows: top...bottom, columns: start...end)
    }

    /// Every cell of the active cell's group, as Command-A selects them.
    public func selectingGroup(in shape: BaseTableShape) -> BaseCellSelection {
        guard let rowRange = allRows(in: shape), let columnRange = allColumns(in: shape) else { return self }
        return BaseCellSelection(active: active, rows: rowRange, columns: columnRange)
    }

    /// The selected columns, all the way down the group, as Control-Space selects them.
    public func selectingColumns(in shape: BaseTableShape) -> BaseCellSelection {
        guard let rowRange = allRows(in: shape) else { return self }
        return BaseCellSelection(active: active, rows: rowRange, columns: columns)
    }

    /// The selected rows, all the way across, as Shift-Space selects them.
    public func selectingRows(in shape: BaseTableShape) -> BaseCellSelection {
        guard let columnRange = allColumns(in: shape) else { return self }
        return BaseCellSelection(active: active, rows: rows, columns: columnRange)
    }

    /// Only the active cell, as Escape leaves it.
    public var collapsed: BaseCellSelection { BaseCellSelection(active) }

    /// The same place in a table that changed, moved in where the table got smaller, or `nil` when the table
    /// has no cells left. A group that's gone or folded hands the keyboard to the nearest one that shows rows.
    public func fitted(to shape: BaseTableShape) -> BaseCellSelection? {
        guard shape.hasCells else { return nil }
        var group = min(active.group, shape.rowCounts.count - 1)
        if shape.rowCounts[group] == 0, let nearest = shape.group(after: group) ?? shape.group(before: group) {
            group = nearest
        }
        let lastRow = shape.rowCounts[group] - 1
        let lastColumn = shape.columnCount - 1
        let position = Position(group: group, row: min(active.row, lastRow), column: min(active.column, lastColumn))
        guard group == active.group else { return BaseCellSelection(position) }
        return BaseCellSelection(active: position, rows: rows.clamped(to: 0...lastRow), columns: columns.clamped(to: 0...lastColumn))
    }

    private func allRows(in shape: BaseTableShape) -> ClosedRange<Int>? {
        guard shape.rowCounts.indices.contains(active.group), shape.rowCounts[active.group] > 0 else { return nil }
        return 0...shape.rowCounts[active.group] - 1
    }

    private func allColumns(in shape: BaseTableShape) -> ClosedRange<Int>? {
        shape.columnCount > 0 ? 0...shape.columnCount - 1 : nil
    }

    private func target(of move: Move, crossingGroups: Bool, in shape: BaseTableShape) -> Position {
        var position = active
        let lastColumn = shape.columnCount - 1
        let lastRow = shape.rowCounts[position.group] - 1
        switch move {
        case .left: position.column = max(position.column - 1, 0)
        case .right: position.column = min(position.column + 1, lastColumn)
        case .firstColumn: position.column = 0
        case .lastColumn: position.column = lastColumn
        case .firstRow: position.row = 0
        case .lastRow: position.row = lastRow
        case .up: position = Self.up(from: position, by: 1, crossingGroups: crossingGroups, in: shape)
        case .down: position = Self.down(from: position, by: 1, crossingGroups: crossingGroups, in: shape)
        case .pageUp(let rows): position = Self.up(from: position, by: max(rows, 1), crossingGroups: crossingGroups, in: shape)
        case .pageDown(let rows): position = Self.down(from: position, by: max(rows, 1), crossingGroups: crossingGroups, in: shape)
        case .next:
            if position.column < lastColumn {
                position.column += 1
            } else if position.row < lastRow {
                position = Position(group: position.group, row: position.row + 1, column: 0)
            } else if let group = shape.group(after: position.group) {
                position = Position(group: group, row: 0, column: 0)
            }
        case .previous:
            if position.column > 0 {
                position.column -= 1
            } else if position.row > 0 {
                position = Position(group: position.group, row: position.row - 1, column: lastColumn)
            } else if let group = shape.group(before: position.group) {
                position = Position(group: group, row: shape.rowCounts[group] - 1, column: lastColumn)
            }
        }
        return position
    }

    private static func down(from start: Position, by steps: Int, crossingGroups: Bool, in shape: BaseTableShape) -> Position {
        var position = start
        for _ in 0..<steps {
            if position.row < shape.rowCounts[position.group] - 1 {
                position.row += 1
            } else if crossingGroups, let group = shape.group(after: position.group) {
                position.group = group
                position.row = 0
            } else {
                break
            }
        }
        return position
    }

    private static func up(from start: Position, by steps: Int, crossingGroups: Bool, in shape: BaseTableShape) -> Position {
        var position = start
        for _ in 0..<steps {
            if position.row > 0 {
                position.row -= 1
            } else if crossingGroups, let group = shape.group(before: position.group) {
                position.group = group
                position.row = shape.rowCounts[group] - 1
            } else {
                break
            }
        }
        return position
    }
}

extension BaseTable {
    /// The rows of group `index`. A table without groups is one group.
    public func rows(inGroup index: Int) -> [Row] {
        guard let groups else { return index == 0 ? rows : [] }
        return groups.indices.contains(index) ? groups[index].rows : []
    }

    /// The row a position in the table is on, when the position is in the table.
    public func row(at position: BaseCellSelection.Position) -> Row? {
        let rows = rows(inGroup: position.group)
        return rows.indices.contains(position.row) && columns.indices.contains(position.column) ? rows[position.row] : nil
    }

    /// Where the cell of `path` in column `key` is, by group, row and column.
    public func position(ofRow path: String, column key: String) -> BaseCellSelection.Position? {
        guard let column = columns.firstIndex(where: { $0.key == key }) else { return nil }
        for (group, rows) in (groups?.map(\.rows) ?? [rows]).enumerated() {
            if let row = rows.firstIndex(where: { $0.item.path == path }) {
                return BaseCellSelection.Position(group: group, row: row, column: column)
            }
        }
        return nil
    }
}
