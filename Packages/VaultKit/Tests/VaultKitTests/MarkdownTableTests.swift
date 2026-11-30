import Foundation
import Testing
@testable import VaultKit

/// Reading a pipe table cell by cell, and the edits the editor's table makes to it.
@Suite struct MarkdownTableTests {
    let note = "Antes\n\n| Dia | Foco |\n| --- | :-: |\n| Seg | Pernas |\n| Qua | Costas |\n\nDepois\n"

    private func table(_ text: String) throws -> MarkdownTable {
        try #require(MarkdownTable.parse(text as NSString, in: NSRange(location: 0, length: (text as NSString).length)))
    }

    private func applying(_ edit: TextEdit?, to text: String) throws -> String {
        let edit = try #require(edit)
        return (text as NSString).replacingCharacters(in: edit.range, with: edit.replacement)
    }

    private func at(_ row: Int, _ column: Int) -> MarkdownTable.Position {
        MarkdownTable.Position(row: row, column: column)
    }

    // MARK: Reading

    @Test func readsCellsRowsAndAlignments() throws {
        let table = try table(note)
        #expect(table.columnCount == 2)
        #expect(table.rowCount == 3)
        #expect(table.alignments == [.none, .center])
        #expect(table.text(at: at(0, 0)) == "Dia")
        #expect(table.text(at: at(2, 1)) == "Costas")
        #expect(table.range == (note as NSString).range(of: "| Dia | Foco |\n| --- | :-: |\n| Seg | Pernas |\n| Qua | Costas |\n"))
        #expect(table.headerLine == (note as NSString).range(of: "| Dia | Foco |\n"))
        #expect(table.markdown == "| Dia | Foco |\n| --- | :-: |\n| Seg | Pernas |\n| Qua | Costas |")
    }

    @Test func readsATableWithoutOuterPipes() throws {
        let table = try table("Nome | Nota\n:-- | --:\nAna | 10\n")
        #expect(table.columnCount == 2)
        #expect(table.alignments == [.left, .right])
        #expect(table.text(at: at(1, 0)) == "Ana")
        #expect(table.text(at: at(1, 1)) == "10")
    }

    /// cmark-gfm keeps a pipe after a backslash in its cell, however many backslashes come before it, and splits at
    /// every other pipe, even inside code.
    @Test func keepsEscapedPipesInTheirCell() throws {
        let table = try table("| a | b | c |\n|---|---|---|\n| [[Nota\\|apelido]] | x \\\\| y | `p|q` |\n")
        #expect(table.text(at: at(1, 0)) == "[[Nota\\|apelido]]")
        #expect(table.text(at: at(1, 1)) == "x \\\\| y")
        #expect(table.text(at: at(1, 2)) == "`p")
    }

    @Test func readsRaggedRowsAsTheHeaderDoes() throws {
        let table = try table("| a | b |\n| - | - |\n| 1 |\n| 1 | 2 | 3 |\n")
        #expect(table.rowCount == 3)
        #expect(table.text(at: at(1, 1)) == "")
        #expect(table.text(at: at(2, 1)) == "2")
        #expect(table.text(at: at(2, 2)) == "")
    }

    @Test func readsCRLFLines() throws {
        let text = "| a | b |\r\n| - | - |\r\n| 1 | 2 |\r\n"
        let table = try table(text)
        #expect(table.text(at: at(1, 1)) == "2")
        #expect(table.range.length == (text as NSString).length)
        #expect(table.headerLine == NSRange(location: 0, length: 11))
    }

    /// cmark starts a table's range on the paragraph line above its header.
    @Test func findsTheHeaderUnderAParagraph() throws {
        let text = "texto\n| a | b |\n| - | - |\n| 1 | 2 |\n"
        let table = try table(text)
        #expect(table.text(at: at(0, 0)) == "a")
        #expect(table.range.location == 6)
    }

    @Test func leavesAnIDLineOutOfTheRows() throws {
        let text = "| a | b |\n| - | - |\n| 1 | 2 |\n^tabela\n"
        let table = try table(text)
        #expect(table.rowCount == 2)
        #expect(table.range.length == (text as NSString).length)
    }

    @Test func readsNoTableWithoutADelimiterRow() {
        let text = "| a | b |\n| 1 | 2 |\n" as NSString
        #expect(MarkdownTable.parse(text, in: NSRange(location: 0, length: text.length)) == nil)
        let mismatched = "| a | b |\n| - |\n" as NSString
        #expect(MarkdownTable.parse(mismatched, in: NSRange(location: 0, length: mismatched.length)) == nil)
    }

    // MARK: Cells

    @Test func setsACellAndLeavesTheRestAlone() throws {
        let edited = try applying(table(note).settingText("Ombros", at: at(1, 1)), to: note)
        #expect(edited == note.replacingOccurrences(of: "| Seg | Pernas |", with: "| Seg | Ombros |"))
        #expect(try table(note).settingText("Pernas", at: at(1, 1)) == nil)
    }

    @Test func escapesPipesAndLineBreaksInACell() throws {
        let edited = try applying(table(note).settingText("[[Treino|treino]] e\nmais \\| x", at: at(1, 1)), to: note)
        #expect(edited.contains("| Seg | [[Treino\\|treino]] e mais \\| x |\n"))
        #expect(try table(edited).text(at: at(1, 1)) == "[[Treino\\|treino]] e mais \\| x")
    }

    @Test func fillsAnEmptyCellOrOneARaggedRowLacks() throws {
        let text = "| a | b |\n| --- | --- |\n|     |     |\n| 1 |\n"
        let empty = try applying(table(text).settingText("x", at: at(1, 0)), to: text)
        #expect(empty == "| a | b |\n| --- | --- |\n| x |     |\n| 1 |\n")
        let missing = try applying(table(text).settingText("2", at: at(2, 1)), to: text)
        #expect(missing == "| a | b |\n| --- | --- |\n|     |     |\n| 1 | 2 |\n")
        let cleared = try applying(table(text).settingText("", at: at(0, 1)), to: text)
        #expect(cleared == "| a |     |\n| --- | --- |\n|     |     |\n| 1 |\n")
    }

    /// Leaving a cell without typing writes nothing, even a cell that a short row leaves out.
    @Test func writesNothingForACellThatKeepsItsText() throws {
        for text in [note, "| A | B | C |\n| - | - | - |\n| 1 |\n| 1 | 2 | 3 | 4 |\n", "| a | b |\r\n| - | - |\r\n| 1 |\r\nloose |\r\n"] {
            let table = try table(text)
            for row in 0..<table.rowCount {
                for column in 0..<table.columnCount {
                    let cell = at(row, column)
                    #expect(table.settingText(table.text(at: cell), at: cell) == nil, "\(text.debugDescription) \(row),\(column)")
                }
            }
        }
    }

    @Test func keepsTheWayARowWritesItsPipes() throws {
        let compact = "|a|b|\n|---|---|\n|1||\n"
        #expect(try applying(table(compact).settingText("2", at: at(1, 1)), to: compact) == "|a|b|\n|---|---|\n|1|2|\n")
        // A backslash at the end of a cell would escape the pipe after it.
        #expect(try applying(table(compact).settingText("c:\\", at: at(1, 0)), to: compact) == "|a|b|\n|---|---|\n|c:\\ ||\n")

        let bare = "a | b\n-- | --\n1 | 2\n"
        #expect(try applying(table(bare).settingText("um", at: at(1, 0)), to: bare) == "a | b\n-- | --\num | 2\n")
        // An empty first cell needs the pipe before it, or the row would read as one cell.
        #expect(try applying(table(bare).settingText("", at: at(1, 0)), to: bare) == "a | b\n-- | --\n|   | 2\n")
    }

    // MARK: Rows

    @Test func insertsRowsAboveBelowAndAtTheEnd() throws {
        let table = try table(note)
        #expect(try applying(table.insertingRow(at: 1), to: note).contains("| :-: |\n|     |     |\n| Seg |"))
        #expect(try applying(table.insertingRow(at: 2), to: note).contains("| Pernas |\n|     |     |\n| Qua |"))
        #expect(try applying(table.insertingRow(at: 3), to: note).contains("| Costas |\n|     |     |\n\nDepois"))
        #expect(table.insertingRow(at: 0) == nil)
        #expect(table.insertingRow(at: 4) == nil)
    }

    @Test func insertsARowAtTheEndOfTheNote() throws {
        let text = "|a|b|\n|-|-|\n|1|2|"
        #expect(try applying(table(text).insertingRow(at: 2), to: text) == "|a|b|\n|-|-|\n|1|2|\n| | |")
        let crlf = "| a | b |\r\n| --- | --- |\r\n| 1 | 2 |\r\n"
        #expect(try applying(table(crlf).insertingRow(at: 2), to: crlf) == crlf + "|     |     |\r\n")
    }

    @Test func insertsARowAboveTheIDLine() throws {
        let text = "| a |\n| - |\n| 1 |\n^tabela\n"
        #expect(try applying(table(text).insertingRow(at: 2), to: text) == "| a |\n| - |\n| 1 |\n|   |\n^tabela\n")
    }

    @Test func deletesRows() throws {
        let table = try table(note)
        #expect(try applying(table.deletingRow(1), to: note) == note.replacingOccurrences(of: "| Seg | Pernas |\n", with: ""))
        #expect(table.deletingRow(0) == nil)
        let end = "|a|\n|-|\n|1|\n|2|"
        #expect(try applying(self.table(end).deletingRow(2), to: end) == "|a|\n|-|\n|1|")
    }

    @Test func movesRowsAndKeepsTheLineBreaksInPlace() throws {
        let text = "| a |\r\n| - |\r\n| 1 |\r\n| 2 |"
        let moved = try applying(table(text).movingRow(2, to: 1), to: text)
        #expect(moved == "| a |\r\n| - |\r\n| 2 |\r\n| 1 |")
        #expect(try table(text).movingRow(1, to: 0) == nil)
    }

    @Test func sortsRowsByAColumn() throws {
        let text = "| n | x |\n| - | - |\n| 10 | a |\n|  | b |\n| 9 | c |\n| 9 | d |\n^id\n"
        let ascending = try applying(table(text).sortingRows(byColumn: 0, ascending: true), to: text)
        #expect(ascending == "| n | x |\n| - | - |\n| 9 | c |\n| 9 | d |\n| 10 | a |\n|  | b |\n^id\n")
        let descending = try applying(table(text).sortingRows(byColumn: 0, ascending: false), to: text)
        #expect(descending == "| n | x |\n| - | - |\n| 10 | a |\n| 9 | c |\n| 9 | d |\n|  | b |\n^id\n")
        #expect(try table(text).sortingRows(byColumn: 1, ascending: true) == nil)
    }

    // MARK: Columns

    @Test func insertsColumns() throws {
        let table = try table(note)
        #expect(try applying(table.insertingColumn(at: 1), to: note).contains(
            "| Dia |     | Foco |\n| --- | --- | :-: |\n| Seg |     | Pernas |\n| Qua |     | Costas |\n"
        ))
        #expect(try applying(table.insertingColumn(at: 0), to: note).contains("|     | Dia | Foco |\n| --- | --- | :-: |\n"))
        #expect(try applying(table.insertingColumn(at: 2), to: note).contains("| Dia | Foco |     |\n| --- | :-: | --- |\n"))
        let bare = "a | b\n-- | --\n1 | 2\n"
        // A row without outer pipes gets one next to an empty cell, which would read as no cell at all.
        #expect(try applying(self.table(bare).insertingColumn(at: 2), to: bare) == "a | b |     |\n-- | -- | ---\n1 | 2 |     |\n")
        #expect(try applying(self.table(bare).insertingColumn(at: 0), to: bare) == "|     | a | b\n--- | -- | --\n|     | 1 | 2\n")
    }

    @Test func deletesColumns() throws {
        let text = "| a | b | c |\n| - | :- | - |\n| 1 | 2 | 3 |\n| 4 |\n"
        let deleted = try applying(table(text).deletingColumn(1), to: text)
        #expect(deleted == "| a | c |\n| - | - |\n| 1 | 3 |\n| 4 |\n")
        #expect(try table(deleted).alignments == [.none, .none])
        let single = "| a |\n| - |\n"
        #expect(try table(single).deletingColumn(0) == nil)
    }

    @Test func movesColumnsWithTheirAlignment() throws {
        let text = "a | b\n:- | --:\n1 | 2\n"
        let moved = try applying(table(text).movingColumn(0, to: 1), to: text)
        #expect(moved == "b | a\n--: | :-\n2 | 1\n")
        #expect(try table(moved).alignments == [.right, .left])
    }

    @Test func alignsAColumn() throws {
        let table = try table(note)
        #expect(try applying(table.aligningColumn(0, .left), to: note).contains("| :--- | :-: |"))
        #expect(try applying(table.aligningColumn(1, .right), to: note).contains("| --- | -: |"))
        #expect(try applying(table.aligningColumn(1, .none), to: note).contains("| --- | - |"))
        #expect(table.aligningColumn(1, .center) == nil)
    }

    /// Every edit leaves the lines around the table, and the rows it doesn't touch, as they were.
    @Test func keepsEverythingElseByteForByte() throws {
        let table = try table(note)
        let edits = [
            table.settingText("x", at: at(2, 0)), table.insertingRow(at: 2), table.deletingRow(2), table.movingRow(1, to: 2),
            table.insertingColumn(at: 1), table.deletingColumn(0), table.movingColumn(1, to: 0),
            table.sortingRows(byColumn: 1, ascending: true), table.aligningColumn(0, .right),
        ]
        for edit in edits {
            let edited = try applying(edit, to: note)
            #expect(edited.hasPrefix("Antes\n\n|"))
            #expect(edited.hasSuffix("|\n\nDepois\n"))
            #expect(try self.table(edited).rowCount >= 2)
        }
        let edit = try #require(table.settingText("x", at: at(2, 0)))
        #expect(NSIntersectionRange(edit.range, (note as NSString).range(of: "| Seg | Pernas |")).length == 0)
    }

    // MARK: Inserting a table

    @Test(arguments: [
        // The text before, with the caret at ‸, and what Insert Table leaves.
        ("‸", "|     |     |\n| --- | --- |\n|     |     |\n"),
        ("Texto‸", "Texto\n\n|     |     |\n| --- | --- |\n|     |     |\n"),
        ("Texto\n‸", "Texto\n\n|     |     |\n| --- | --- |\n|     |     |\n"),
        ("Antes\n\n‸\n\nDepois", "Antes\n\n|     |     |\n| --- | --- |\n|     |     |\n\nDepois"),
        ("Antes\n‸\nDepois", "Antes\n\n|     |     |\n| --- | --- |\n|     |     |\n\nDepois"),
        ("Um ‸dois", "Um \n\n|     |     |\n| --- | --- |\n|     |     |\n\ndois"),
        ("a\r\n‸\r\n", "a\r\n\r\n|     |     |\r\n| --- | --- |\r\n|     |     |\r\n"),
    ])
    func insertsAnEmptyTable(before: String, after: String) throws {
        let caret = (before as NSString).range(of: "‸")
        let text = (before as NSString).replacingCharacters(in: caret, with: "")
        let (edit, start) = MarkdownTable.insertion(replacing: NSRange(location: caret.location, length: 0), in: text as NSString)
        let result = try applying(edit, to: text)
        #expect(result == after)
        let table = try self.table(result)
        #expect((result as NSString).substring(from: start).hasPrefix("|     |     |"))
        #expect(table.columnCount == 2 && table.rowCount == 2)
        // The caret lands under the table, out of its lines.
        let caretAfter = try #require(edit.caret)
        #expect(caretAfter == NSMaxRange(table.range))
    }
}
