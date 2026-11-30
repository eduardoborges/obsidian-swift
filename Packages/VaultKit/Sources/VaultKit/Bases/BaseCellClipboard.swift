import Foundation

/// Cells copied from a base's table: the text the clipboard holds, and the values behind it.
public struct BaseCellCopy: Equatable, Sendable {
    /// Tab-separated values without the column titles, for spreadsheets and plain text.
    public let tabSeparated: String
    /// A Markdown table with the column titles.
    public let markdown: String
    /// Each cell's text, row by row, as `tabSeparated` holds it before quoting.
    let texts: [[String]]
    /// Each cell's value, row by row: a note property's value, or `nil` for a formula or file column. Obsidian also
    /// puts these on the clipboard with its own copies, and a paste writes them as they are.
    let values: [[BaseValue?]]
}

/// Text pasted on a base's table, read the way Obsidian's table reads it.
public struct BaseCellClipboard: Equatable, Sendable {
    /// The pasted cells, row by row. `nil` for a single value, which fills every cell it lands on.
    public let cells: [[String]]?
    public let text: String
    /// The values behind `cells` when the text is a copy from a table.
    let values: [[BaseValue?]]?
    /// Whether one row of `cells` fills every row of the block. Text that ends with a line break holds whole
    /// lines, like a copied column whose last cell is empty, so its rows don't repeat.
    private let repeatsRow: Bool

    /// Text with a tab in it is a table of tab-separated values, as spreadsheets and the table itself copy
    /// them. Lines pasted on a selection of more than one row go one to a row. Anything else is one value, out
    /// of the quotes a copy puts around a value with a quote or a line break.
    ///
    /// When the text is `copy`'s, the last copy from a table, the paste writes the values copied rather than
    /// reading the text again, as Obsidian does with its own copies. A whole list, a list item with a comma
    /// and an empty cell then come back as they were.
    public init(text: String, onRows rowCount: Int = 1, copy: BaseCellCopy? = nil) {
        let text = Self.normalizingLineBreaks(text)
        repeatsRow = !text.hasSuffix("\n")
        if let copy, text == Self.normalizingLineBreaks(copy.tabSeparated), !copy.texts.isEmpty {
            self.text = text
            cells = copy.texts
            values = copy.values
        } else if text.contains("\t") || (rowCount > 1 && text.contains("\n")) {
            self.text = text
            cells = Self.cells(fromTabSeparated: text)
            values = nil
        } else {
            self.text = Self.unquoted(text) ?? text
            cells = nil
            values = nil
        }
    }

    public var isEmpty: Bool { text.isEmpty }

    /// The text for the cell `row` rows and `column` columns into the block it's pasted on. A single row or
    /// column repeats to fill the block, as in Obsidian, and a cell past the end of a larger one gets nothing.
    /// Lines that end with a line break don't repeat.
    func text(row: Int, column: Int) -> String? {
        guard let cells else { return text }
        return Self.index(row: row, column: column, in: cells, repeatingRow: repeatsRow).map { cells[$0.row][$0.column] }
    }

    /// The value copied for that cell, when the text is a copy from a table and the cell was a note property.
    func value(row: Int, column: Int) -> BaseValue? {
        guard let values, let index = Self.index(row: row, column: column, in: values, repeatingRow: repeatsRow) else { return nil }
        return values[index.row][index.column]
    }

    private static func index<Cell>(row: Int, column: Int, in cells: [[Cell]], repeatingRow: Bool) -> (row: Int, column: Int)? {
        let line = cells.count == 1 && repeatingRow ? 0 : row
        guard cells.indices.contains(line) else { return nil }
        let index = cells[line].count > 1 ? column : 0
        return cells[line].indices.contains(index) ? (line, index) : nil
    }

    /// Tab-separated values, where a field in double quotes can hold tabs, line breaks and doubled quotes, as
    /// spreadsheets and Obsidian quote them. A line break at the very end doesn't start another row.
    static func cells(fromTabSeparated text: String) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var rest = Substring(text)
        while true {
            if let (field, after) = quotedField(at: rest) {
                row.append(field)
                rest = after
            } else {
                let end = rest.firstIndex { $0 == "\t" || $0 == "\n" } ?? rest.endIndex
                row.append(String(rest[..<end]))
                rest = rest[end...]
            }
            guard let separator = rest.popFirst() else { break }
            if separator == "\n" {
                rows.append(row)
                row = []
                if rest.isEmpty { return rows }
            }
        }
        rows.append(row)
        return rows
    }

    /// The field in double quotes at the start of `text`, and the text after its closing quote. Quotes count only
    /// around a whole field: a quote that never closes, or closes before more text, is part of the text, as in
    /// `"Dune" by Herbert`.
    private static func quotedField(at text: Substring) -> (String, Substring)? {
        guard text.first == "\"" else { return nil }
        var field = ""
        var rest = text.dropFirst()
        while let character = rest.popFirst() {
            guard character == "\"" else {
                field.append(character)
                continue
            }
            if rest.first == "\"" {
                field.append(rest.removeFirst())
            } else if rest.isEmpty || rest.first == "\t" || rest.first == "\n" {
                return (field, rest)
            } else {
                return nil
            }
        }
        return nil
    }

    /// A whole text in double quotes, the way a copy quotes a field: with its own quotes doubled, and quoted
    /// only because it holds a quote, a tab or a line break. Quotes around text that didn't need them are the
    /// text's own, so they stay.
    private static func unquoted(_ text: String) -> String? {
        guard text.count >= 2, text.hasPrefix("\""), text.hasSuffix("\"") else { return nil }
        let inside = String(text.dropFirst().dropLast())
        guard !inside.replacingOccurrences(of: "\"\"", with: "").contains("\""),
              inside.contains("\"\"") || inside.contains("\t") || inside.contains("\n") else { return nil }
        return inside.replacingOccurrences(of: "\"\"", with: "\"")
    }

    /// `\r\n` is a single `Character` in Swift, so line breaks become `\n` before the text is split.
    private static func normalizingLineBreaks(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    }
}

/// A value the table writes into a note's property, for a paste or for clearing cells.
public struct BaseCellWrite: Equatable, Sendable {
    public let path: String
    public let key: String
    public let value: BaseValue

    public init(path: String, key: String, value: BaseValue) {
        self.path = path
        self.key = key
        self.value = value
    }
}

/// What a paste does to the table: the values it writes, the block of cells it covers, which becomes the
/// selection, and why some cells were left as they were.
public struct BaseCellPaste: Sendable {
    /// The values that change. A cell that already holds what's pasted isn't written.
    public let writes: [BaseCellWrite]
    public let selection: BaseCellSelection
    public let problems: [String]
    /// Whether the block holds a cell the paste may write, changed or not.
    public let reachesWritableCell: Bool
}

/// Copying cells, pasting on them and clearing them, as Obsidian's table does.
extension BaseTable {
    /// The selected cells as Obsidian copies them: tab-separated values without the column titles, which is what
    /// it puts on the clipboard as plain text, a Markdown table with them, and the note properties' values.
    public func copying(_ selection: BaseCellSelection) -> BaseCellCopy {
        let allRows = rows(inGroup: selection.active.group)
        let rows = selection.rows.filter(allRows.indices.contains).map { allRows[$0] }
        let columns = selection.columns.filter(columns.indices.contains)
        let texts = rows.map { row in columns.map { row.copiedText(at: $0, key: self.columns[$0].key) } }
        let values = rows.map { row in columns.map { row.copiedValue(at: $0, of: self.columns[$0]) } }
        let tabSeparated = texts.map { $0.map(Self.tabSeparatedField).joined(separator: "\t") }.joined(separator: "\n")
        let titles = columns.map { self.columns[$0].title }
        let markdown = ([titles, titles.map { _ in "---" }] + texts).map { line in
            "| " + line.map(Self.markdownCell).joined(separator: " | ") + " |"
        }.joined(separator: "\n")
        return BaseCellCopy(tabSeparated: tabSeparated, markdown: markdown, texts: texts, values: values)
    }

    /// What pasting `clipboard` on `selection` writes. A table of values starts at the selection's top left, or
    /// at the active cell when only it is selected, and covers at least the selection. Only note properties
    /// that `canWrite` allows change. A value copied from a table is written as it was, and text is read as its
    /// column's type, from `types`. A single value pasted on a list goes on the end of it as one more item, as in
    /// Obsidian.
    public func pasting(
        _ clipboard: BaseCellClipboard, on selection: BaseCellSelection, types: [String: PropertyType],
        canWrite: (Row, Column) -> Bool
    ) -> BaseCellPaste {
        let rows = rows(inGroup: selection.active.group)
        let height = clipboard.cells?.count ?? 0
        let width = clipboard.cells?.first?.count ?? 0
        let active = selection.active
        var top = active.row, bottom = active.row + max(height, 1) - 1
        var start = active.column, end = active.column + max(width, 1) - 1
        if !selection.isSingleCell {
            top = selection.rows.lowerBound
            bottom = max(selection.rows.upperBound, active.row + height - 1)
            start = selection.columns.lowerBound
            end = max(selection.columns.upperBound, active.column + width - 1)
        }
        bottom = min(bottom, rows.count - 1)
        end = min(end, columns.count - 1)
        guard top <= bottom, start <= end else {
            return BaseCellPaste(writes: [], selection: selection, problems: [], reachesWritableCell: false)
        }

        var writes: [BaseCellWrite] = []
        var problems: [String] = []
        var reachesWritableCell = false
        for rowIndex in top...bottom {
            let row = rows[rowIndex]
            for columnIndex in start...end {
                let column = columns[columnIndex]
                guard column.isProperty, canWrite(row, column) else { continue }
                reachesWritableCell = true
                guard let text = clipboard.text(row: rowIndex - top, column: columnIndex - start) else { continue }
                let type = types[column.key] ?? .text
                do {
                    let value: BaseValue
                    if let copied = clipboard.value(row: rowIndex - top, column: columnIndex - start) {
                        value = copied
                    } else if clipboard.cells == nil, let items = Self.listItems(row.cells[columnIndex], type: type) {
                        let itemType = type == .tags ? PropertyType.tags : .list
                        guard let item = itemType.item(from: text) else { continue }
                        value = .list(items + [item])
                    } else {
                        value = try type.value(from: text)
                    }
                    if value != row.cells[columnIndex] {
                        writes.append(BaseCellWrite(path: row.item.path, key: column.key, value: value))
                    }
                } catch {
                    problems.append(error.message)
                }
            }
        }
        let covered = BaseCellSelection(active: active, rows: top...bottom, columns: start...end)
        return BaseCellPaste(writes: writes, selection: covered, problems: problems, reachesWritableCell: reachesWritableCell)
    }

    /// Clears the note properties among the selected cells that `canWrite` allows, as Delete does in Obsidian.
    public func clearing(_ selection: BaseCellSelection, canWrite: (Row, Column) -> Bool) -> [BaseCellWrite] {
        let rows = rows(inGroup: selection.active.group)
        return selection.rows.filter(rows.indices.contains).flatMap { rowIndex in
            selection.columns.filter(columns.indices.contains).compactMap { columnIndex -> BaseCellWrite? in
                let row = rows[rowIndex], column = columns[columnIndex]
                guard column.isProperty, canWrite(row, column), !row.cells[columnIndex].isEmpty else { return nil }
                return BaseCellWrite(path: row.item.path, key: column.key, value: .null)
            }
        }
    }

    /// The items a single pasted value goes after: a list's, or none for an empty list or tags cell.
    private static func listItems(_ value: BaseValue, type: PropertyType) -> [BaseValue]? {
        switch value {
        case .list(let items): items
        case .null where type == .list || type == .tags: []
        default: nil
        }
    }

    /// A field in double quotes, with its quotes doubled, when it holds a quote, a tab or a line break.
    private static func tabSeparatedField(_ text: String) -> String {
        guard text.contains(where: { $0 == "\"" || $0 == "\t" || $0.isNewline }) else { return text }
        return "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    private static func markdownCell(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline).joined(separator: " ").replacingOccurrences(of: "|", with: "\\|")
    }
}

extension BaseTable.Row {
    /// A cell as the clipboard holds it as text: as you'd type it in the cell. The name column holds the note's
    /// name, and an error nothing.
    func copiedText(at index: Int, key: String) -> String {
        if key == "file.name" { return item.name }
        if case .error = cells[index] { return "" }
        return cells[index].editingText
    }

    /// A note property's value, which a paste writes as it is. A value the app can't write back exactly is left
    /// to its text.
    func copiedValue(at index: Int, of column: BaseTable.Column) -> BaseValue? {
        guard column.isProperty, !readOnlyKeys.contains(column.key) else { return nil }
        if case .error = cells[index] { return nil }
        return cells[index]
    }
}
