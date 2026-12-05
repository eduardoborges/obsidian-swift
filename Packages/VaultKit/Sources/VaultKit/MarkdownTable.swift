import Foundation
import Markdown

/// A GFM pipe table as a note writes it, with every cell's place in the text, and the edits the editor's table
/// makes to it. Each edit is one `TextEdit` over the table's lines, so it undoes in one step, and the rows it
/// doesn't change keep their text byte for byte.
///
/// Cells read the way cmark-gfm reads them: a pipe right after a backslash belongs to the cell, inside code or a
/// `[[Note\|alias]]` too, and any other pipe ends it. A row shorter than the header reads as if it had empty cells,
/// and one that's longer loses what's past the header's last column.
public struct MarkdownTable: Equatable, Sendable {
    public enum Alignment: Equatable, Sendable {
        case none, left, center, right
    }

    /// A cell of the grid. Row 0 is the header, and the rows under it count from 1.
    public struct Position: Hashable, Sendable {
        public let row: Int
        public let column: Int

        public init(row: Int, column: Int) {
            self.row = row
            self.column = column
        }
    }

    struct Cell: Equatable, Sendable {
        /// Between the pipes around the cell, spaces included.
        let range: NSRange
        let text: String
        /// The cell's Markdown, without the spaces around it.
        let contentRange: NSRange
        let content: String
    }

    /// A line of the table.
    struct Row: Equatable, Sendable {
        /// The line, without its line break.
        let range: NSRange
        let text: String
        /// The line break after the row, empty on the note's last line.
        let lineBreak: String
        /// The quote marks and indentation before the row.
        let prefix: String
        /// How many `>` marks the prefix holds.
        let quoteMarks: Int
        let hasLeadingPipe: Bool
        let hasTrailingPipe: Bool
        /// The spaces at the end of the line.
        let trailing: String
        let cells: [Cell]
    }

    /// The table's lines, from the header row to its last line, with that line's line break.
    public let range: NSRange
    /// The header row, the delimiter row under it, then the body's rows.
    let lines: [Row]
    /// A line holding only `^id` right under the table. cmark reads it as a row, and Obsidian as the table's id, so
    /// it shows in no row and no edit moves it.
    let blockID: Row?
    public let alignments: [Alignment]
    /// How many quotes deep the table sits: the `>` marks on its header's line.
    let quoteDepth: Int

    public var columnCount: Int { lines[0].cells.count }
    /// The header and the rows under it.
    public var rowCount: Int { lines.count - 1 }

    /// The header row's line, with its line break.
    public var headerLine: NSRange {
        NSRange(location: lines[0].range.location, length: lines[0].range.length + (lines[0].lineBreak as NSString).length)
    }

    /// The table without its quote marks, indentation or `^id` line, one row per line, as reading view would parse it.
    public var markdown: String {
        lines.map { String($0.text.dropFirst($0.prefix.count)) }.joined(separator: "\n")
    }

    /// The Markdown in a cell, as written, escaped pipes included. Empty for a cell a short row leaves out.
    public func text(at position: Position) -> String {
        guard let cell = cell(at: position) else { return "" }
        return cell.content
    }

    private func cell(at position: Position) -> Cell? {
        guard (0..<rowCount).contains(position.row), (0..<columnCount).contains(position.column) else { return nil }
        let cells = lines[lineIndex(ofRow: position.row)].cells
        return position.column < cells.count ? cells[position.column] : nil
    }

    private func lineIndex(ofRow row: Int) -> Int {
        row == 0 ? 0 : row + 1
    }

    /// The cell that `location`, a place in the note, is in: a pipe goes with the cell before it, the delimiter row
    /// with the header, the `^id` line with the last row, and the end of a short row with its last cell. `nil`
    /// outside the table.
    public func position(at location: Int) -> Position? {
        guard NSLocationInRange(location, range) || location == NSMaxRange(range),
              let index = lines.lastIndex(where: { $0.range.location <= location }) else { return nil }
        let cells = lines[index].cells
        let column = cells.firstIndex { location <= NSMaxRange($0.range) } ?? cells.count - 1
        return Position(row: max(index - 1, 0), column: min(column, columnCount - 1))
    }

    // MARK: Parsing

    /// Reads the table in `range`, which holds whole lines. cmark can start a table's range on the lines of the
    /// paragraph above its header, so the header is the line right above the first delimiter row, as `| --- |`.
    /// `nil` when no line pair there makes a header and a delimiter row with the same number of cells.
    ///
    /// Every row of a table in a quote has as many `>` marks as its header, since one more would start a quote
    /// inside it. A `>` past them is the first cell's text.
    public static func parse(_ text: NSString, in range: NSRange) -> MarkdownTable? {
        guard let table = parse(text, in: range, quoteDepth: .max) else { return nil }
        let isDeeper = (table.lines + [table.blockID].compactMap { $0 }).contains { $0.quoteMarks > table.quoteDepth }
        return isDeeper ? parse(text, in: range, quoteDepth: table.quoteDepth) : table
    }

    /// Reads the table with at most `quoteDepth` quote marks before each row.
    private static func parse(_ text: NSString, in range: NSRange, quoteDepth: Int) -> MarkdownTable? {
        var rows: [Row] = []
        text.enumerateSubstrings(in: range, options: [.byLines, .substringNotRequired]) { _, line, enclosing, _ in
            let lineBreak = text.substring(with: NSRange(location: NSMaxRange(line), length: NSMaxRange(enclosing) - NSMaxRange(line)))
            rows.append(row(in: text, line: line, lineBreak: lineBreak, quoteDepth: quoteDepth))
        }
        guard let delimiter = rows.indices.dropFirst().first(where: { index in
            isDelimiter(rows[index]) && rows[index].cells.count == rows[index - 1].cells.count
        }) else { return nil }

        // A blank line ends the table, as does a quote's line with nothing after its marks.
        let end = rows[delimiter...].firstIndex { $0.text.dropFirst($0.prefix.count).allSatisfy(isBlank) } ?? rows.count
        var lines = Array(rows[(delimiter - 1)..<end])
        var blockID: Row?
        if lines.count > 2, let last = lines.last, isBlockID(last) {
            blockID = lines.removeLast()
        }
        let last = blockID ?? lines[lines.count - 1]
        let start = lines[0].range.location
        return MarkdownTable(
            range: NSRange(location: start, length: NSMaxRange(last.range) + (last.lineBreak as NSString).length - start),
            lines: lines,
            blockID: blockID,
            alignments: lines[1].cells.map { alignment(of: $0.content) },
            quoteDepth: lines[0].quoteMarks
        )
    }

    private static func row(in text: NSString, line: NSRange, lineBreak: String, quoteDepth: Int) -> Row {
        let end = NSMaxRange(line)
        let (quoteMarks, marksEnd) = Self.quoteMarks(in: text, from: line.location, to: end, upTo: quoteDepth)
        var start = marksEnd
        while start < end, isSpace(text.character(at: start)) {
            start += 1
        }
        var contentEnd = end
        while contentEnd > start, isSpace(text.character(at: contentEnd - 1)) {
            contentEnd -= 1
        }

        let hasLeadingPipe = start < contentEnd && text.character(at: start) == Code.pipe
        let cellsStart = hasLeadingPipe ? start + 1 : start
        let hasTrailingPipe = contentEnd > cellsStart && text.character(at: contentEnd - 1) == Code.pipe
            && text.character(at: contentEnd - 2) != Code.backslash
        let cellsEnd = hasTrailingPipe ? contentEnd - 1 : contentEnd

        var cells: [Cell] = []
        var cellStart = cellsStart
        for index in cellsStart..<max(cellsEnd, cellsStart) where text.character(at: index) == Code.pipe {
            guard index == 0 || text.character(at: index - 1) != Code.backslash else { continue }
            cells.append(cell(in: text, range: NSRange(location: cellStart, length: index - cellStart)))
            cellStart = index + 1
        }
        cells.append(cell(in: text, range: NSRange(location: cellStart, length: cellsEnd - cellStart)))

        return Row(
            range: line,
            text: text.substring(with: line),
            lineBreak: lineBreak,
            prefix: text.substring(with: NSRange(location: line.location, length: start - line.location)),
            quoteMarks: quoteMarks,
            hasLeadingPipe: hasLeadingPipe,
            hasTrailingPipe: hasTrailingPipe,
            trailing: text.substring(with: NSRange(location: contentEnd, length: end - contentEnd)),
            cells: cells
        )
    }

    /// How many quote marks, up to `depth`, open the text from `start` to `end`, and where the last one ends.
    static func quoteMarks(in text: NSString, from start: Int, to end: Int, upTo depth: Int) -> (count: Int, end: Int) {
        var count = 0
        var location = start
        while count < depth, let next = quoteMarkEnd(in: text, from: location, to: end) {
            location = next
            count += 1
        }
        return (count, location)
    }

    /// Where a quote mark that starts at `location` ends: up to three spaces, the `>` and a space or tab after it.
    private static func quoteMarkEnd(in text: NSString, from location: Int, to end: Int) -> Int? {
        var index = location
        while index < end, index - location < 3, isSpace(text.character(at: index)) {
            index += 1
        }
        guard index < end, text.character(at: index) == Code.quote else { return nil }
        index += 1
        if index < end, isSpace(text.character(at: index)) {
            index += 1
        }
        return index
    }

    private static func cell(in text: NSString, range: NSRange) -> Cell {
        var start = range.location
        var end = NSMaxRange(range)
        while start < end, isSpace(text.character(at: start)) {
            start += 1
        }
        while end > start, isSpace(text.character(at: end - 1)) {
            end -= 1
        }
        let content = NSRange(location: start, length: end - start)
        return Cell(range: range, text: text.substring(with: range), contentRange: content, content: text.substring(with: content))
    }

    private static func isDelimiter(_ row: Row) -> Bool {
        row.cells.allSatisfy { $0.content.wholeMatch(of: /:?-+:?/) != nil }
    }

    private static func isBlockID(_ row: Row) -> Bool {
        guard let first = row.cells.first, first.content.wholeMatch(of: /\^[A-Za-z0-9-]+/) != nil else { return false }
        return row.cells.dropFirst().allSatisfy(\.content.isEmpty)
    }

    private static func alignment(of delimiter: String) -> Alignment {
        switch (delimiter.hasPrefix(":"), delimiter.hasSuffix(":")) {
        case (true, true): .center
        case (true, false): .left
        case (false, true): .right
        case (false, false): .none
        }
    }

    private static func isSpace(_ character: unichar) -> Bool {
        character == Code.space || character == Code.tab
    }

    // MARK: Edits

    /// Writes `text` into a cell, on one line, with its pipes escaped so they don't split the cell, as Obsidian asks
    /// for `[[Note\|alias]]` in a table. A cell that a short row leaves out gets the empty cells before it too.
    public func settingText(_ text: String, at position: Position) -> TextEdit? {
        guard (0..<rowCount).contains(position.row), (0..<columnCount).contains(position.column) else { return nil }
        let markdown = Self.escaped(text)
        let index = lineIndex(ofRow: position.row)
        let line = lines[index]
        let cell = cell(at: position)
        // A short row reads as if it had the empty cells it leaves out.
        guard (cell?.content ?? "") != markdown else { return nil }
        if let cell {
            // A backslash right before the pipe would escape it.
            let touchesPipe = NSMaxRange(cell.contentRange) == NSMaxRange(cell.range)
            if !cell.content.isEmpty, !markdown.isEmpty, !(touchesPipe && markdown.hasSuffix("\\")) {
                return finished(TextEdit(range: cell.contentRange, replacement: markdown, caret: nil))
            }
        }
        var cells = line.cells.map(\.text)
        while cells.count <= position.column {
            cells.append(emptyCell(forColumn: cells.count))
        }
        cells[position.column] = markdown.isEmpty ? emptyCell(forColumn: position.column) : padded(markdown)
        return finished(replacingLines(index...index, with: [rebuilt(line, cells: cells)]))
    }

    /// Adds an empty row that takes row number `row`, from 1, under the header, to one past the last row.
    public func insertingRow(at row: Int) -> TextEdit? {
        guard (1...rowCount).contains(row) else { return nil }
        let header = lines[0]
        let newRow = rebuilt(
            Row(range: header.range, text: "", lineBreak: "", prefix: header.prefix, quoteMarks: header.quoteMarks, hasLeadingPipe: header.hasLeadingPipe,
                hasTrailingPipe: header.hasTrailingPipe, trailing: "", cells: []),
            cells: (0..<columnCount).map(emptyCell(forColumn:))
        )
        if row < rowCount {
            let next = lines[lineIndex(ofRow: row)]
            return finished(TextEdit(range: NSRange(location: next.range.location, length: 0), replacement: newRow + newline, caret: nil))
        }
        // Under the last row, and above a `^id` line, which stays the table's last.
        let last = lines[lines.count - 1]
        guard !last.lineBreak.isEmpty else {
            return finished(TextEdit(range: NSRange(location: NSMaxRange(last.range), length: 0), replacement: newline + newRow, caret: nil))
        }
        let location = NSMaxRange(last.range) + (last.lineBreak as NSString).length
        return finished(TextEdit(range: NSRange(location: location, length: 0), replacement: newRow + newline, caret: nil))
    }

    /// Takes out a row under the header, with its line.
    public func deletingRow(_ row: Int) -> TextEdit? {
        guard (1..<rowCount).contains(row) else { return nil }
        let index = lineIndex(ofRow: row)
        let line = lines[index]
        guard line.lineBreak.isEmpty else {
            return finished(TextEdit(range: NSRange(location: line.range.location, length: line.range.length + (line.lineBreak as NSString).length), replacement: "", caret: nil))
        }
        // The note's last line: the line break before it goes instead.
        let previousEnd = NSMaxRange(lines[index - 1].range)
        return finished(TextEdit(range: NSRange(location: previousEnd, length: NSMaxRange(line.range) - previousEnd), replacement: "", caret: nil))
    }

    /// Moves a row under the header to `target`, another row under the header. The line breaks stay in place.
    public func movingRow(_ row: Int, to target: Int) -> TextEdit? {
        guard (1..<rowCount).contains(row), (1..<rowCount).contains(target), row != target else { return nil }
        let from = lineIndex(ofRow: row)
        let to = lineIndex(ofRow: target)
        let span = min(from, to)...max(from, to)
        var texts = lines[span].map(\.text)
        texts.insert(texts.remove(at: from - span.lowerBound), at: to - span.lowerBound)
        return finished(replacingLines(span, with: texts))
    }

    /// Adds an empty column that takes column number `column`, from 0 to `columnCount`.
    public func insertingColumn(at column: Int) -> TextEdit? {
        guard (0...columnCount).contains(column) else { return nil }
        let delimiter = isPadded ? " --- " : "---"
        let empty = String(repeating: " ", count: (delimiter as NSString).length)
        let texts = lines.enumerated().map { index, line in
            var cells = line.cells.map(\.text)
            while cells.count < column {
                cells.append(emptyCell(forColumn: cells.count))
            }
            cells.insert(index == 1 ? delimiter : empty, at: column)
            return rebuilt(line, cells: cells)
        }
        return finished(replacingLines(0...(lines.count - 1), with: texts))
    }

    /// Takes a column out of every row. A table keeps at least one.
    public func deletingColumn(_ column: Int) -> TextEdit? {
        guard columnCount > 1, (0..<columnCount).contains(column) else { return nil }
        let texts = lines.map { line in
            guard column < line.cells.count else { return line.text }
            var cells = line.cells.map(\.text)
            cells.remove(at: column)
            if cells.isEmpty {
                // A blank line would end the table, so the row keeps an empty cell.
                cells = [emptyCell(forColumn: column + 1)]
            }
            return rebuilt(line, cells: cells)
        }
        return finished(replacingLines(0...(lines.count - 1), with: texts))
    }

    /// Moves a column to `target` in every row, its alignment included.
    public func movingColumn(_ column: Int, to target: Int) -> TextEdit? {
        guard (0..<columnCount).contains(column), (0..<columnCount).contains(target), column != target else { return nil }
        let texts = lines.map { line in
            // A short row that has neither cell stays as it is.
            guard line.cells.count > min(column, target) else { return line.text }
            var cells = line.cells.map(\.text)
            while cells.count <= max(column, target) {
                cells.append(emptyCell(forColumn: cells.count))
            }
            cells.insert(cells.remove(at: column), at: target)
            return rebuilt(line, cells: cells)
        }
        return finished(replacingLines(0...(lines.count - 1), with: texts))
    }

    /// Puts the rows under the header in the order of the text a column shows, as Obsidian does: `**Total**` sorts
    /// as `Total`, numbers compare by value, and case and accents don't count. Rows that tie keep their order, and
    /// an empty cell comes first going up and last going down. `nil` when the order doesn't change.
    public func sortingRows(byColumn column: Int, ascending: Bool) -> TextEdit? {
        guard (0..<columnCount).contains(column), lines.count > 3 else { return nil }
        let body = Array(lines[2...])
        let keys = shownText(ofColumn: column)
        let order = body.indices.sorted { first, second in
            switch Self.compare(keys[first], keys[second]) {
            case .orderedSame: first < second
            case .orderedAscending: ascending
            case .orderedDescending: !ascending
            }
        }
        return finished(replacingLines(2...(lines.count - 1), with: order.map { body[$0].text }))
    }

    /// The text each row under the header shows in `column`, as reading view renders its Markdown.
    private func shownText(ofColumn column: Int) -> [String] {
        let rendered = ReadingModel.blocks(for: markdown, readsFootnotes: false).lazy.compactMap { block -> TableBlock? in
            switch block {
            case .table(let table), .anchored(_, .table(let table)): table
            default: nil
            }
        }.first
        return (1..<rowCount).map { row in
            if let cells = rendered?.rows.dropFirst(row - 1).first, cells.indices.contains(column) {
                return cells[column].plainText
            }
            return text(at: Position(row: row, column: column))
        }
    }

    /// Obsidian sorts with `Intl.Collator`, comparing numbers by value and ignoring case and accents.
    private static func compare(_ a: String, _ b: String) -> ComparisonResult {
        a.compare(b, options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive, .numeric], range: nil, locale: .current)
    }

    /// Aligns a column's text with colons in the delimiter row: `:---` left, `:---:` center, `---:` right.
    public func aligningColumn(_ column: Int, _ alignment: Alignment) -> TextEdit? {
        guard (0..<columnCount).contains(column), alignments[column] != alignment else { return nil }
        let delimiter = lines[1]
        let cell = delimiter.cells[column]
        let dashes = String(repeating: "-", count: max(cell.content.count { $0 == "-" }, 1))
        let marks = switch alignment {
        case .none: dashes
        case .left: ":" + dashes
        case .center: ":" + dashes + ":"
        case .right: dashes + ":"
        }
        var cells = delimiter.cells.map(\.text)
        let text = cell.text as NSString
        cells[column] = text.replacingCharacters(in: NSRange(location: cell.contentRange.location - cell.range.location, length: cell.contentRange.length), with: marks)
        return finished(replacingLines(1...1, with: [rebuilt(delimiter, cells: cells)]))
    }

    /// Replaces the lines in `span` with `texts`, one each, keeping the line breaks where they are. `nil` when
    /// nothing changes.
    private func replacingLines(_ span: ClosedRange<Int>, with texts: [String]) -> TextEdit? {
        var replacement = ""
        var original = ""
        for (offset, index) in span.enumerated() {
            replacement += texts[offset]
            original += lines[index].text
            if index < span.upperBound {
                replacement += lines[index].lineBreak
                original += lines[index].lineBreak
            }
        }
        guard replacement != original else { return nil }
        let start = lines[span.lowerBound].range.location
        return TextEdit(range: NSRange(location: start, length: NSMaxRange(lines[span.upperBound].range) - start), replacement: replacement, caret: nil)
    }

    // MARK: Keeping it a table

    /// `edit`, or one that writes the whole table with a pipe at both ends of every line, as Obsidian's own table
    /// editor does, when `edit` would leave lines that cmark or Obsidian's Live Preview no longer reads as the
    /// table. A table without outer pipes needs them once it's down to one column, which would read as a heading,
    /// or once a row's first cell starts a list or a quote. Obsidian also stops reading it as a table once a line
    /// starts with a pipe, as a row with an empty first cell does, or its header ends with one. Obsidian draws a table
    /// in a callout the way reading view does, and reading view reads it as cmark does, so only cmark counts there.
    private func finished(_ edit: TextEdit?) -> TextEdit? {
        guard let edit else { return nil }
        let local = NSRange(location: edit.range.location - range.location, length: edit.range.length)
        let source = self.source as NSString
        guard local.location >= 0, NSMaxRange(local) <= source.length else { return edit }
        let text = source.replacingCharacters(in: local, with: edit.replacement) as NSString
        // A first cell that now starts with `>` is text, not one more quote mark.
        guard let edited = Self.parse(text, in: NSRange(location: 0, length: text.length), quoteDepth: quoteDepth) else { return edit }
        let breaksTable = readsAsOneTable && !edited.readsAsOneTable
        let leavesObsidian = quoteDepth == 0 && isReadByObsidian && !edited.isReadByObsidian
        guard breaksTable || leavesObsidian else { return edit }
        let start = lines[0].range.location
        let end = NSMaxRange(lines[lines.count - 1].range)
        return TextEdit(range: NSRange(location: start, length: end - start), replacement: edited.withOuterPipes, caret: nil)
    }

    /// The table's text as the note has it, its `^id` line included.
    private var source: String {
        (lines + [blockID].compactMap { $0 }).map { $0.text + $0.lineBreak }.joined()
    }

    /// Whether cmark reads the lines as one table with all of its rows.
    private var readsAsOneTable: Bool {
        let document = Document(parsing: markdown)
        guard document.childCount == 1, let table = document.child(at: 0) as? Markdown.Table else { return false }
        return table.head.childCount == columnCount && table.body.childCount == rowCount - 1
    }

    /// Whether Obsidian's Live Preview reads the lines as a table, by its own patterns. With outer pipes, the
    /// header and delimiter rows start and end with a pipe and every row starts with one. Without, those two rows
    /// neither start nor end with a pipe, and every row has a pipe but doesn't start with one.
    private var isReadByObsidian: Bool {
        let (header, delimiter) = (lines[0].text, lines[1].text)
        let rows = lines.dropFirst(2).map(\.text)
        let bare = /\s*[^|].*?\|.*[^|]\s*/
        if header.wholeMatch(of: bare) != nil, delimiter.wholeMatch(of: bare) != nil {
            return rows.allSatisfy { $0.prefixMatch(of: /\s*[^|].*\|/) != nil }
        }
        let piped = /\|(?:[^|]+\|)+?\s*/
        if header.wholeMatch(of: piped) != nil, delimiter.wholeMatch(of: piped) != nil {
            return rows.allSatisfy { $0.hasPrefix("|") }
        }
        return false
    }

    /// The table's lines with a pipe at both ends of each, and the line breaks between them.
    private var withOuterPipes: String {
        lines.indices.map { index in
            let line = lines[index]
            return rebuilt(line, cells: line.cells.map(\.text), outerPipes: true) + (index < lines.count - 1 ? line.lineBreak : "")
        }.joined()
    }

    // MARK: Writing rows

    /// The table's line break, for new rows.
    private var newline: String {
        lines[0].lineBreak.isEmpty ? "\n" : lines[0].lineBreak
    }

    /// Whether the table writes its cells with a space on each side, as `| a |`, rather than as `|a|`. The header
    /// decides, by its first cell with a pipe on its left.
    private var isPadded: Bool {
        let header = lines[0]
        let cells = header.hasLeadingPipe ? header.cells : Array(header.cells.dropFirst())
        guard let first = cells.first(where: { !$0.text.isEmpty }) else { return true }
        return first.text.first == " " || first.text.first == "\t"
    }

    private func padded(_ markdown: String) -> String {
        isPadded ? " \(markdown) " : markdown
    }

    /// An empty cell as wide as the delimiter row's, so a new row lines up with the delimiter.
    private func emptyCell(forColumn column: Int) -> String {
        let delimiter = lines[1].cells
        let width = column < delimiter.count ? (delimiter[column].text as NSString).length : 3
        return String(repeating: " ", count: max(width, 1))
    }

    /// `line` with `cells` in place of its own, keeping its indentation, its outer pipes and its spaces. A cell moved
    /// next to a pipe gets a space on that side in a table that writes them, and at a side without a pipe it loses
    /// its spaces. A row without an outer pipe gets one where its first or last cell is empty, since `| b` would
    /// read as a single cell. `outerPipes` gives every row both.
    private func rebuilt(_ line: Row, cells: [String], outerPipes: Bool = false) -> String {
        guard !cells.isEmpty else { return line.text }
        let leading = outerPipes || line.hasLeadingPipe || cells[0].allSatisfy(Self.isBlank)
        let trailing = outerPipes || line.hasTrailingPipe || cells[cells.count - 1].allSatisfy(Self.isBlank)
        let pad = isPadded
        let written = cells.enumerated().map { index, cell -> String in
            guard !cell.allSatisfy(Self.isBlank) else { return cell }
            var cell = cell
            let pipeBefore = index > 0 || leading
            let pipeAfter = index < cells.count - 1 || trailing
            if !pipeBefore {
                cell = String(cell.drop(while: Self.isBlank))
            } else if pad, let first = cell.first, !Self.isBlank(first) {
                cell = " " + cell
            }
            if !pipeAfter {
                cell = String(cell.reversed().drop(while: Self.isBlank).reversed())
            } else if let last = cell.last, !Self.isBlank(last), pad || last == "\\" {
                cell += " "
            }
            return cell
        }
        return line.prefix + (leading ? "|" : "") + written.joined(separator: "|") + (trailing ? "|" : "") + line.trailing
    }

    private static func isBlank(_ character: Character) -> Bool {
        character == " " || character == "\t"
    }

    /// `text` as a cell's Markdown: on one line, with a backslash before every pipe that has none, and without
    /// the spaces around it.
    public static func escaped(_ text: String) -> String {
        var result = ""
        var previous: Character?
        for character in text {
            if character.isNewline {
                result.append(" ")
            } else if character == "|", previous != "\\" {
                result += "\\|"
            } else {
                result.append(character)
            }
            previous = character
        }
        return result.trimmingCharacters(in: .whitespaces)
    }

    // MARK: Moving between cells

    /// A key that moves the keyboard from one cell to another.
    public enum CellKey: Sendable {
        case tab, backtab, newline
    }

    /// Where a key goes from a cell.
    public enum CellMove: Equatable, Sendable {
        case cell(Position)
        /// Adds an empty row as row number `row`, as `insertingRow(at:)` does, and goes to `cell` in it.
        case newRow(Int, then: Position)
        /// Shift-Tab in the first header cell.
        case none
    }

    /// Where `key` goes from `cell`, as in Obsidian's table editor. Tab goes to the next cell, and from the last
    /// one to a new row. Shift-Tab goes to the cell before. Return goes to the cell below, and from the last row to
    /// a new row in the same column.
    public func move(_ key: CellKey, from cell: Position) -> CellMove {
        switch key {
        case .tab:
            if cell.column + 1 < columnCount { return .cell(Position(row: cell.row, column: cell.column + 1)) }
            if cell.row + 1 < rowCount { return .cell(Position(row: cell.row + 1, column: 0)) }
            return .newRow(rowCount, then: Position(row: rowCount, column: 0))
        case .backtab:
            if cell.column > 0 { return .cell(Position(row: cell.row, column: cell.column - 1)) }
            if cell.row > 0 { return .cell(Position(row: cell.row - 1, column: columnCount - 1)) }
            return .none
        case .newline:
            let below = Position(row: cell.row + 1, column: cell.column)
            return cell.row + 1 < rowCount ? .cell(below) : .newRow(cell.row + 1, then: below)
        }
    }

    // MARK: Inserting a table

    /// What Insert Table writes, as Obsidian's command does: two empty columns, the header and one row.
    public static let emptyTable = ["|     |     |", "| --- | --- |", "|     |     |"]

    /// Puts an empty table under the line where `selection` ends, as Obsidian's command does, so no text goes and
    /// no line splits. An empty line takes the table itself. The table gets a blank line above and below it unless
    /// the note starts or ends there, since a line of text right under a table would read as one of its rows. The
    /// caret goes to the line under the table, so the table shows as a grid. `table` is where it starts.
    ///
    /// In a callout, every line the table adds keeps the line's quote marks, a line with nothing after its marks
    /// counts as blank, and the caret goes past the marks of the line under the table. The editor draws a grid in
    /// a quote only inside a callout, so in any other quote the table goes under it.
    ///
    /// Obsidian goes by the selection's anchor, which a text view doesn't tell apart from its other end, so a
    /// selection over several lines gets the table under its last one.
    public static func insertion(below selection: NSRange, in text: NSString) -> (edit: TextEdit, table: Int) {
        let quoted = insertion(below: selection, in: text, keepingQuote: true)
        guard quoted.depth > 0 else { return (quoted.edit, quoted.table) }
        let result = text.replacingCharacters(in: quoted.edit.range, with: quoted.edit.replacement)
        if LivePreview.analyze(result).renderedTables.contains(where: { $0.range.location == quoted.table }) {
            return (quoted.edit, quoted.table)
        }
        let plain = insertion(below: selection, in: text, keepingQuote: false)
        return (plain.edit, plain.table)
    }

    private static func insertion(below selection: NSRange, in text: NSString, keepingQuote: Bool) -> (edit: TextEdit, table: Int, depth: Int) {
        let end = selection.length > 0 ? NSMaxRange(selection) - 1 : selection.location
        var lineStart = 0
        var lineEnd = 0
        var contentsEnd = 0
        text.getLineStart(&lineStart, end: &lineEnd, contentsEnd: &contentsEnd, for: NSRange(location: min(max(end, 0), text.length), length: 0))
        let newline = lineEnd > contentsEnd ? text.substring(with: NSRange(location: contentsEnd, length: lineEnd - contentsEnd)) : "\n"
        let (depth, marksEnd) = quoteMarks(in: text, from: lineStart, to: contentsEnd, upTo: keepingQuote ? .max : 0)
        var marks = text.substring(with: NSRange(location: lineStart, length: marksEnd - lineStart))
        if depth > 0, marks.last.map(isBlank) != true {
            marks += " "
        }
        let blankLine = String(marks.dropLast())
        let line = text.substring(with: NSRange(location: marksEnd, length: contentsEnd - marksEnd))

        var prefix = ""
        if !line.allSatisfy(isBlank) {
            prefix = newline + blankLine + newline
        } else if depth > 0 || !line.isEmpty || (lineStart > 0 && !isBlankLine(at: lineStart - 1, in: text)) {
            prefix = newline
        }
        // The last row needs a line break, and a blank line under it unless one is there already.
        var suffix = ""
        if lineEnd == contentsEnd {
            suffix = newline + marks
        } else if !isBlankLine(at: lineEnd, in: text, inQuote: depth > 0) {
            suffix = newline + blankLine
        }

        let table = emptyTable.map { marks + $0 }.joined(separator: newline)
        let tableStart = contentsEnd + (prefix as NSString).length
        let inserted = prefix + table + suffix
        // Past the last row's line break, which may be the one already in the note, and the quote marks after it.
        var caret = contentsEnd + (inserted as NSString).length
        if suffix.isEmpty {
            let next = text.lineRange(for: NSRange(location: lineEnd, length: 0))
            caret += quoteMarks(in: text, from: lineEnd, to: NSMaxRange(next), upTo: .max).end - contentsEnd
        }
        return (TextEdit(range: NSRange(location: contentsEnd, length: 0), replacement: inserted, caret: caret), tableStart, depth)
    }

    /// Whether the line at `location` is blank. In a quote, a line with nothing after its quote marks counts too.
    private static func isBlankLine(at location: Int, in text: NSString, inQuote: Bool) -> Bool {
        guard inQuote else { return isBlankLine(at: location, in: text) }
        let line = text.lineRange(for: NSRange(location: location, length: 0))
        let marksEnd = quoteMarks(in: text, from: line.location, to: NSMaxRange(line), upTo: .max).end
        let rest = text.substring(with: NSRange(location: marksEnd, length: NSMaxRange(line) - marksEnd))
        return rest.allSatisfy { isBlank($0) || $0.isNewline }
    }

    private static func isBlankLine(at location: Int, in text: NSString) -> Bool {
        let line = text.lineRange(for: NSRange(location: location, length: 0))
        return text.substring(with: line).allSatisfy { isBlank($0) || $0.isNewline }
    }
}

private enum Code {
    static let pipe = UInt16(UInt8(ascii: "|"))
    static let backslash = UInt16(UInt8(ascii: "\\"))
    static let space = UInt16(UInt8(ascii: " "))
    static let tab = UInt16(UInt8(ascii: "\t"))
    static let quote = UInt16(UInt8(ascii: ">"))
}
