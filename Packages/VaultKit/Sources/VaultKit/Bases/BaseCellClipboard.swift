import Foundation

/// Text pasted on a base's table, read the way Obsidian's table reads it.
public struct BaseCellClipboard: Equatable, Sendable {
    /// The pasted cells, row by row. `nil` for a single value, which fills every cell it lands on.
    public let cells: [[String]]?
    public let text: String

    /// Text with a tab in it is a table of tab-separated values, as spreadsheets and the table itself copy
    /// them. Lines pasted on a selection of more than one row go one to a row. Anything else is one value, out
    /// of the quotes a copy puts around a value with a quote or a line break.
    public init(text: String, onRows rowCount: Int = 1) {
        let text = Self.normalizingLineBreaks(text)
        if text.contains("\t") || (rowCount > 1 && text.contains("\n")) {
            self.text = text
            cells = Self.cells(fromTabSeparated: text)
        } else {
            self.text = Self.unquoted(text) ?? text
            cells = nil
        }
    }

    public var isEmpty: Bool { text.isEmpty }

    /// The text for the cell `row` rows and `column` columns into the block it's pasted on. A single row or
    /// column repeats to fill the block, as in Obsidian, and a cell past the end of a larger one gets nothing.
    func text(row: Int, column: Int) -> String? {
        guard let cells else { return text }
        let line = cells.count > 1 ? row : 0
        guard cells.indices.contains(line) else { return nil }
        let index = cells[line].count > 1 ? column : 0
        return cells[line].indices.contains(index) ? cells[line][index] : nil
    }

    /// Tab-separated values, where a field in double quotes can hold tabs, line breaks and doubled quotes, as
    /// spreadsheets and Obsidian quote them. A line break at the very end doesn't start another row.
    static func cells(fromTabSeparated text: String) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var isQuoted = false
        var characters = Array(text)[...]
        while let character = characters.popFirst() {
            if isQuoted {
                if character != "\"" {
                    field.append(character)
                } else if characters.first == "\"" {
                    field.append(characters.removeFirst())
                } else {
                    isQuoted = false
                }
                continue
            }
            switch character {
            case "\"" where field.isEmpty: isQuoted = true
            case "\t":
                row.append(field)
                field = ""
            case "\n":
                row.append(field)
                rows.append(row)
                row = []
                field = ""
            default: field.append(character)
            }
        }
        if !field.isEmpty || !row.isEmpty {
            row.append(field)
            rows.append(row)
        }
        return rows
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
    public let writes: [BaseCellWrite]
    public let selection: BaseCellSelection
    public let problems: [String]
}

/// Copying cells, pasting on them and clearing them, as Obsidian's table does.
extension BaseTable {
    /// The selected cells as tab-separated values without the column titles, which is what Obsidian puts on the
    /// clipboard as plain text, and as a Markdown table with them.
    public func copiedText(_ selection: BaseCellSelection) -> (tabSeparated: String, markdown: String) {
        let rows = rows(inGroup: selection.active.group)
        let columns = selection.columns.filter(columns.indices.contains)
        let cells = selection.rows.filter(rows.indices.contains).map { index in
            columns.map { rows[index].copiedText(at: $0, key: self.columns[$0].key) }
        }
        let tabSeparated = cells.map { $0.map(Self.tabSeparatedField).joined(separator: "\t") }.joined(separator: "\n")
        let titles = columns.map { self.columns[$0].title }
        let markdown = ([titles, titles.map { _ in "---" }] + cells).map { line in
            "| " + line.map(Self.markdownCell).joined(separator: " | ") + " |"
        }.joined(separator: "\n")
        return (tabSeparated, markdown)
    }

    /// What pasting `clipboard` on `selection` writes. A table of values starts at the selection's top left, or
    /// at the active cell when only it is selected, and covers at least the selection. Only note properties
    /// that `canWrite` allows change, each read as its column's type, from `types`. A single value pasted on a
    /// list goes on the end of it.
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
        guard top <= bottom, start <= end else { return BaseCellPaste(writes: [], selection: selection, problems: []) }

        var writes: [BaseCellWrite] = []
        var problems: [String] = []
        for rowIndex in top...bottom {
            let row = rows[rowIndex]
            for columnIndex in start...end {
                let column = columns[columnIndex]
                guard column.isProperty, canWrite(row, column),
                      let text = clipboard.text(row: rowIndex - top, column: columnIndex - start) else { continue }
                let type = types[column.key] ?? .text
                do {
                    let value: BaseValue
                    if clipboard.cells == nil, case .list(let items) = row.cells[columnIndex] {
                        let added = try (type == .tags ? PropertyType.tags : .list).value(from: text)
                        guard case .list(let new) = added else { continue }
                        value = .list(items + new)
                    } else {
                        value = try type.value(from: text)
                    }
                    writes.append(BaseCellWrite(path: row.item.path, key: column.key, value: value))
                } catch {
                    problems.append(error.message)
                }
            }
        }
        let covered = BaseCellSelection(active: active, rows: top...bottom, columns: start...end)
        return BaseCellPaste(writes: writes, selection: covered, problems: problems)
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
    /// A cell as the clipboard holds it: as you'd type it in the cell, so pasting it back gives the same value.
    /// The name column holds the note's name, and an error nothing.
    func copiedText(at index: Int, key: String) -> String {
        if key == "file.name" { return item.name }
        if case .error = cells[index] { return "" }
        return cells[index].editingText
    }
}
