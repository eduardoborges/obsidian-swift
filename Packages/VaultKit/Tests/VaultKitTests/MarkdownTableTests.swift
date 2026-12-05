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

    @Test func findsTheCellAtAPlaceInTheNote() throws {
        let table = try table(note)
        let text = note as NSString
        func position(of string: String, offset: Int = 0) -> MarkdownTable.Position? {
            table.position(at: text.range(of: string).location + offset)
        }
        #expect(position(of: "| Dia") == at(0, 0))
        #expect(position(of: "Foco") == at(0, 1))
        #expect(position(of: ":-:", offset: 1) == at(0, 1))
        #expect(position(of: "Seg") == at(1, 0))
        // The pipe after a cell goes with it, and the one before the next cell's text starts that cell.
        #expect(position(of: "Seg |", offset: 4) == at(1, 0))
        #expect(position(of: "Seg |", offset: 5) == at(1, 1))
        #expect(position(of: "Costas |", offset: 8) == at(2, 1))
        #expect(position(of: "Antes") == nil)
        #expect(position(of: "Depois") == nil)

        let ragged = try self.table("| a | b |\n| - | - |\n| 1 |\n^id")
        #expect(ragged.position(at: 22) == at(1, 0))
        #expect(ragged.position(at: 27) == at(1, 0))
    }

    /// A table in a callout has the quote's marks on every line, which belong to no cell.
    @Test func readsATableInAQuote() throws {
        let text = "> [!note] Título\n> | a | b |\n> | :- | -: |\n> | 1 | 2 |\n>\n> Depois\n"
        let table = try table(text)
        #expect(table.columnCount == 2)
        #expect(table.rowCount == 2)
        #expect(table.alignments == [.left, .right])
        #expect(table.text(at: at(0, 0)) == "a")
        #expect(table.text(at: at(1, 1)) == "2")
        // A line with nothing past its marks ends the table, as a blank line does.
        #expect(table.range == (text as NSString).range(of: "> | a | b |\n> | :- | -: |\n> | 1 | 2 |\n"))
        #expect(table.markdown == "| a | b |\n| :- | -: |\n| 1 | 2 |")
        #expect(table.position(at: (text as NSString).range(of: "> | 1").location) == at(1, 0))

        let nested = try self.table(">> [!tip]\n> > a | b\n>> --- | ---\n> >   1 | 2\n")
        #expect(nested.text(at: at(0, 0)) == "a")
        #expect(nested.text(at: at(1, 0)) == "1")
        let inList = try self.table("> - item\n>\n>   | a |\n>   | - |\n>   | 1 |\n")
        #expect(inList.text(at: at(1, 0)) == "1")
        #expect(inList.markdown == "| a |\n| - |\n| 1 |")
    }

    /// A `>` past the quote's own marks would start a nested quote, so in a row that cmark reads, it's cell text.
    @Test func readsAQuoteMarkPastTheHeadersAsText() throws {
        let table = try table("> a | b\n> -- | --\n> > x | y\n")
        #expect(table.rowCount == 2)
        #expect(table.text(at: at(1, 0)) == "> x")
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
        // An empty first cell needs the pipe before it, and Obsidian reads a row that starts with one only in a table
        // with outer pipes, so the whole table gets them.
        #expect(try applying(table(bare).settingText("", at: at(1, 0)), to: bare) == "| a | b |\n| -- | -- |\n|   | 2 |\n")
    }

    /// Every line an edit writes in a callout's table starts with the callout's marks.
    @Test func keepsTheQuoteMarksOfATableInACallout() throws {
        let text = "> [!note]\n> | a | b |\n> | --- | --- |\n> | 1 | 2 |\n"
        let table = try table(text)
        #expect(try applying(table.settingText("x", at: at(1, 0)), to: text) == "> [!note]\n> | a | b |\n> | --- | --- |\n> | x | 2 |\n")
        #expect(try applying(table.insertingRow(at: 2), to: text) == text + "> |     |     |\n")
        #expect(try applying(table.insertingColumn(at: 0), to: text)
            == "> [!note]\n> |     | a | b |\n> | --- | --- | --- |\n> |     | 1 | 2 |\n")
        #expect(try applying(table.deletingColumn(1), to: text) == "> [!note]\n> | a |\n> | --- |\n> | 1 |\n")

        let nested = ">> [!tip]\n>> a | b\n>> -- | --\n>> 1 | 2\n"
        #expect(try applying(self.table(nested).insertingRow(at: 2), to: nested) == nested + ">> |   |   |\n")
        // An empty first cell needs its pipe, which goes after the marks. Obsidian reads a table in a callout as
        // reading view does, so the other rows keep their own pipes.
        #expect(try applying(self.table(nested).settingText("", at: at(1, 0)), to: nested) == ">> [!tip]\n>> a | b\n>> -- | --\n>> |   | 2\n")

        let inList = "> - item\n>\n>   | a |\n>   | - |\n>   | 1 |\n"
        #expect(try applying(self.table(inList).insertingRow(at: 2), to: inList) == inList + ">   |   |\n")
    }

    /// A first cell that starts with `>` would start a quote inside the callout, so the row gets its pipes.
    @Test func keepsATableInACalloutWhenACellStartsWithAQuoteMark() throws {
        let text = "> [!note]\n> a | b\n> -- | --\n> 1 | 2\n"
        let edited = try applying(table(text).settingText("> x", at: at(1, 0)), to: text)
        #expect(edited == "> [!note]\n> | a | b |\n> | -- | -- |\n> | > x | 2 |\n")
        #expect(try table(edited).text(at: at(1, 0)) == "> x")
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

    /// As Obsidian sorts: numbers by value, and an empty cell first going up and last going down.
    @Test func sortsRowsByAColumn() throws {
        let text = "| n | x |\n| - | - |\n| 10 | a |\n|  | b |\n| 9 | c |\n| 9 | d |\n^id\n"
        let ascending = try applying(table(text).sortingRows(byColumn: 0, ascending: true), to: text)
        #expect(ascending == "| n | x |\n| - | - |\n|  | b |\n| 9 | c |\n| 9 | d |\n| 10 | a |\n^id\n")
        let descending = try applying(table(text).sortingRows(byColumn: 0, ascending: false), to: text)
        #expect(descending == "| n | x |\n| - | - |\n| 10 | a |\n| 9 | c |\n| 9 | d |\n|  | b |\n^id\n")
        #expect(try table(text).sortingRows(byColumn: 1, ascending: true) == nil)
    }

    /// The text a cell shows decides its place, not its Markdown, and case and accents don't count.
    @Test func sortsByTheTextACellShows() throws {
        let text = "| Item | % |\n| --- | --- |\n| **Total** | **10,36%** |\n| DAS | 2,94% |\n| [[Impostos\\|INSS]] | 4,07% |\n"
        let byName = try applying(table(text).sortingRows(byColumn: 0, ascending: true), to: text)
        #expect(byName == "| Item | % |\n| --- | --- |\n| DAS | 2,94% |\n| [[Impostos\\|INSS]] | 4,07% |\n| **Total** | **10,36%** |\n")
        let byShare = try applying(table(text).sortingRows(byColumn: 1, ascending: true), to: text)
        #expect(byShare == byName)

        let accents = "| a |\n| - |\n| Água |\n| agua |\n| abc |\n"
        let sorted = try applying(table(accents).sortingRows(byColumn: 0, ascending: true), to: accents)
        #expect(sorted == "| a |\n| - |\n| abc |\n| Água |\n| agua |\n")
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
        // An empty cell at either end needs a pipe there, so a table without outer pipes gets them on every line.
        #expect(try applying(self.table(bare).insertingColumn(at: 2), to: bare) == "| a | b |     |\n| -- | -- | --- |\n| 1 | 2 |     |\n")
        #expect(try applying(self.table(bare).insertingColumn(at: 0), to: bare) == "|     | a | b |\n| --- | -- | -- |\n|     | 1 | 2 |\n")
    }

    @Test func deletesColumns() throws {
        let text = "| a | b | c |\n| - | :- | - |\n| 1 | 2 | 3 |\n| 4 |\n"
        let deleted = try applying(table(text).deletingColumn(1), to: text)
        #expect(deleted == "| a | c |\n| - | - |\n| 1 | 3 |\n| 4 |\n")
        #expect(try table(deleted).alignments == [.none, .none])
        let single = "| a |\n| - |\n"
        #expect(try table(single).deletingColumn(0) == nil)
    }

    @Test func emptiesARowThatLosesItsOnlyCell() throws {
        let text = "| A | B | C |\n| - | - | - |\n| 1 |\n| 1 | 2 | 3 | 4 |\n"
        let deleted = try applying(table(text).deletingColumn(0), to: text)
        #expect(deleted == "| B | C |\n| - | - |\n|   |\n| 2 | 3 | 4 |\n")
        let edited = try table(deleted)
        #expect(edited.rowCount == 3)
        #expect(edited.text(at: at(1, 0)).isEmpty && edited.text(at: at(1, 1)).isEmpty)
        #expect(edited.text(at: at(2, 0)) == "2")

        let bare = "a | b | c\n-- | -- | --\n1\n2 | 3 | 4\n"
        let bareDeleted = try applying(table(bare).deletingColumn(0), to: bare)
        #expect(bareDeleted == "b | c\n-- | --\n|    |\n3 | 4\n")
        #expect(try table(bareDeleted).rowCount == 3)
        #expect(try table(bareDeleted).text(at: at(1, 0)).isEmpty)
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

    // MARK: Moving between cells

    @Test func movesBetweenCellsAsObsidianDoes() throws {
        let table = try table(note)
        #expect(table.move(.tab, from: at(0, 0)) == .cell(at(0, 1)))
        #expect(table.move(.tab, from: at(0, 1)) == .cell(at(1, 0)))
        #expect(table.move(.tab, from: at(2, 1)) == .newRow(3, then: at(3, 0)))
        #expect(table.move(.backtab, from: at(1, 0)) == .cell(at(0, 1)))
        #expect(table.move(.backtab, from: at(2, 1)) == .cell(at(2, 0)))
        #expect(table.move(.backtab, from: at(0, 0)) == .none)
        #expect(table.move(.newline, from: at(0, 1)) == .cell(at(1, 1)))
        // Return in the last row adds a row under it, in the same column.
        #expect(table.move(.newline, from: at(2, 1)) == .newRow(3, then: at(3, 1)))

        let headerOnly = try self.table("| a | b |\n| - | - |\n")
        #expect(headerOnly.move(.newline, from: at(0, 1)) == .newRow(1, then: at(1, 1)))
        #expect(headerOnly.move(.tab, from: at(0, 1)) == .newRow(1, then: at(1, 0)))
        #expect(headerOnly.insertingRow(at: 1) != nil)
    }

    // MARK: Staying a table

    /// Tables in every way a note writes them: with and without outer pipes or spaces, ragged, with CRLF, with an
    /// `^id` line, and at the end of the note.
    static let shapes = [
        "| Dia | Foco |\n| --- | :-: |\n| Seg | Pernas |\n| Qua | Costas |\n",
        "|a|b|\n|---|---|\n|1|2|\n|3|4|\n",
        "Fruta | Preço\n--- | ---\nMaçã | 3,50\nBanana | 2,00\n",
        "Nome | Nota\n:-- | --:\nAna | 10\nBia | 9\n",
        "a|b\n-|-\n1|2\n3|4",
        "| A | B | C |\n| - | - | - |\n| 1 |\n| 1 | 2 | 3 | 4 |\n",
        "| a | b |\r\n| - | - |\r\n| 1 | 2 |\r\n| 3 | 4 |\r\n",
        "| a | b |\n| - | - |\n| 1 | 2 |\n| 3 | 4 |\n^tabela\n",
    ]

    /// Every edit, with the size it leaves the table at.
    private func everyEdit(of table: MarkdownTable) -> [(name: String, edit: TextEdit?, rows: Int, columns: Int)] {
        let (rows, columns) = (table.rowCount, table.columnCount)
        var edits: [(String, TextEdit?, Int, Int)] = []
        for row in 0..<rows {
            for column in 0..<columns {
                for text in ["x", "", "- x", "# x", "> x", "1. x", "```", "a|b", "c:\\"] {
                    edits.append(("set \(row),\(column) \(text)", table.settingText(text, at: at(row, column)), rows, columns))
                }
            }
        }
        for row in 1...rows {
            edits.append(("insert row \(row)", table.insertingRow(at: row), rows + 1, columns))
        }
        for row in 1..<rows {
            edits.append(("delete row \(row)", table.deletingRow(row), rows - 1, columns))
            edits.append(("move row \(row) up", table.movingRow(row, to: row - 1), rows, columns))
        }
        for column in 0...columns {
            edits.append(("insert column \(column)", table.insertingColumn(at: column), rows, columns + 1))
        }
        for column in 0..<columns {
            edits.append(("delete column \(column)", table.deletingColumn(column), rows, columns - 1))
            edits.append(("move column \(column) left", table.movingColumn(column, to: column - 1), rows, columns))
            edits.append(("sort \(column)", table.sortingRows(byColumn: column, ascending: false), rows, columns))
            for alignment in [MarkdownTable.Alignment.none, .left, .center, .right] {
                edits.append(("align \(column) \(alignment)", table.aligningColumn(column, alignment), rows, columns))
            }
        }
        return edits
    }

    /// Obsidian's Live Preview patterns for a table's lines, as its app.js writes them: a header and delimiter row
    /// without outer pipes, then one with them, and the rows that carry on each kind.
    private func obsidianReadsATable(_ table: String) -> Bool {
        func matches(_ pattern: String, _ line: String) -> Bool {
            let regex = try? NSRegularExpression(pattern: pattern)
            return regex?.firstMatch(in: line, range: NSRange(location: 0, length: (line as NSString).length)) != nil
        }
        let lines = table.components(separatedBy: .newlines).filter { !$0.isEmpty && !$0.hasPrefix("^") }
        guard lines.count >= 2 else { return false }
        let (bareHeader, pipedHeader) = (#"^\s*[^\|].*?\|.*[^|]\s*$"#, #"^\|(?:[^|]+\|)+?\s*$"#)
        if matches(bareHeader, lines[0]), matches(bareHeader, lines[1]) {
            return lines.dropFirst(2).allSatisfy { matches(#"^\s*[^\|].*\|"#, $0) }
        }
        if matches(pipedHeader, lines[0]), matches(pipedHeader, lines[1]) {
            return lines.dropFirst(2).allSatisfy { matches(#"^\|"#, $0) }
        }
        return false
    }

    /// After any edit, the note still has the one table, at its new size, with the text around it as it was, and
    /// Obsidian still reads it as a table if it did before.
    @Test(arguments: shapes)
    func staysATableThroughEveryEdit(shape: String) throws {
        let after = shape.hasSuffix("\n") ? "\nDepois\n" : ""
        let note = "Antes\n\n" + shape + after
        let span = try #require(LivePreview.analyze(note).renderedTables.first)
        let table = try #require(span.table(in: note as NSString))
        let readByObsidian = obsidianReadsATable(shape)
        for (name, edit, rows, columns) in everyEdit(of: table) {
            guard let edit else { continue }
            let edited = try applying(edit, to: note)
            #expect(edited.hasPrefix("Antes\n\n") && edited.hasSuffix(after), "\(name): \(edited.debugDescription)")
            let tables = LivePreview.analyze(edited).renderedTables
            #expect(tables.count == 1, "\(name): \(edited.debugDescription)")
            let result = try #require(tables.first?.table(in: edited as NSString), "\(name)")
            #expect(result.rowCount == rows && result.columnCount == columns, "\(name): \(edited.debugDescription)")
            if readByObsidian {
                let text = (edited as NSString).substring(with: tables[0].range)
                #expect(obsidianReadsATable(text), "\(name): \(edited.debugDescription)")
            }
        }
    }

    /// The same tables in a callout, one inside another and in a list item in one, with the text after them.
    @Test(arguments: shapes)
    func staysATableInACalloutThroughEveryEdit(shape: String) throws {
        func quoted(_ marks: String) -> String {
            let text = marks + shape.replacingOccurrences(of: "\n", with: "\n" + marks)
            return shape.hasSuffix("\n") ? String(text.dropLast(marks.count)) : text
        }
        for (before, table, after) in [
            ("> [!note] Antes\n", quoted("> "), ">\n> Depois\n"),
            ("> [!note]\n> > [!tip] Antes\n", quoted("> > "), "> >\n> > Depois\n"),
            ("> [!note]\n> - Antes\n>\n", quoted(">   "), ">\n>   Depois\n"),
        ] {
            let end = shape.hasSuffix("\n") ? after : ""
            let note = before + table + end
            let span = try #require(LivePreview.analyze(note).renderedTables.first, "\(note.debugDescription)")
            let parsed = try #require(span.table(in: note as NSString))
            let marks = String(table.prefix { $0 == ">" || $0 == " " })
            for (name, edit, rows, columns) in everyEdit(of: parsed) {
                guard let edit else { continue }
                let edited = try applying(edit, to: note)
                #expect(edited.hasPrefix(before) && edited.hasSuffix(end), "\(name): \(edited.debugDescription)")
                let tables = LivePreview.analyze(edited).renderedTables
                #expect(tables.count == 1, "\(name): \(edited.debugDescription)")
                let result = try #require(tables.first?.table(in: edited as NSString), "\(name)")
                #expect(result.rowCount == rows && result.columnCount == columns, "\(name): \(edited.debugDescription)")
                let rowLines = (edited as NSString).substring(with: result.range).components(separatedBy: .newlines).filter { !$0.isEmpty }
                #expect(rowLines.allSatisfy { $0.hasPrefix(marks) }, "\(name): \(edited.debugDescription)")
            }
        }
    }

    /// Down to one column, a table without outer pipes would read as a heading over a paragraph.
    @Test func givesALastColumnItsPipes() throws {
        let text = "Antes\n\nFruta | Preço\n--- | ---\nMaçã | 3,50\nBanana | 2,00\n\nDepois\n"
        let edited = try applying(table(text).deletingColumn(0), to: text)
        #expect(edited == "Antes\n\n| Preço |\n| --- |\n| 3,50 |\n| 2,00 |\n\nDepois\n")
    }

    // MARK: Inserting a table

    @Test(arguments: [
        // The text before, with the caret at ‸, and what Insert Table leaves.
        ("‸", "|     |     |\n| --- | --- |\n|     |     |\n"),
        ("Texto‸", "Texto\n\n|     |     |\n| --- | --- |\n|     |     |\n"),
        ("Texto\n‸", "Texto\n\n|     |     |\n| --- | --- |\n|     |     |\n"),
        ("Antes\n\n‸\n\nDepois", "Antes\n\n|     |     |\n| --- | --- |\n|     |     |\n\nDepois"),
        ("Antes\n‸\nDepois", "Antes\n\n|     |     |\n| --- | --- |\n|     |     |\n\nDepois"),
        ("Um ‸dois", "Um dois\n\n|     |     |\n| --- | --- |\n|     |     |\n"),
        ("Um ‸dois\ntrês", "Um dois\n\n|     |     |\n| --- | --- |\n|     |     |\n\ntrês"),
        ("a\r\n‸\r\n", "a\r\n\r\n|     |     |\r\n| --- | --- |\r\n|     |     |\r\n"),
        ("a\r\nb‸", "a\r\nb\r\n\r\n|     |     |\r\n| --- | --- |\r\n|     |     |\r\n"),
    ])
    func insertsAnEmptyTable(before: String, after: String) throws {
        let caret = (before as NSString).range(of: "‸")
        let text = (before as NSString).replacingCharacters(in: caret, with: "")
        let (edit, start) = MarkdownTable.insertion(below: NSRange(location: caret.location, length: 0), in: text as NSString)
        let result = try applying(edit, to: text)
        #expect(result == after)
        let table = try self.table(result)
        #expect((result as NSString).substring(from: start).hasPrefix("|     |     |"))
        #expect(table.columnCount == 2 && table.rowCount == 2)
        // The caret lands under the table, out of its lines.
        let caretAfter = try #require(edit.caret)
        #expect(caretAfter == NSMaxRange(table.range))
    }

    /// In a callout, every line the table adds keeps the quote marks, so the lines under it stay inside.
    /// The caret goes past the marks of the line under the table.
    @Test(arguments: [
        ("> [!note] T\n> um‸\n> dois", "> [!note] T\n> um\n>\n> |     |     |\n> | --- | --- |\n> |     |     |\n>‸\n> dois"),
        ("> [!note] T\n> um\n> ‸\n> dois", "> [!note] T\n> um\n> \n> |     |     |\n> | --- | --- |\n> |     |     |\n>‸\n> dois"),
        ("> [!note] T\n> um\n> ‸\n>\n> dois", "> [!note] T\n> um\n> \n> |     |     |\n> | --- | --- |\n> |     |     |\n>‸\n> dois"),
        ("> [!warning]‸\n> corpo", "> [!warning]\n>\n> |     |     |\n> | --- | --- |\n> |     |     |\n>‸\n> corpo"),
        ("> [!note] T\n> > fundo‸", "> [!note] T\n> > fundo\n> >\n> > |     |     |\n> > | --- | --- |\n> > |     |     |\n> > ‸"),
    ])
    func insertsAnEmptyTableInACallout(before: String, after: String) throws {
        let caret = (before as NSString).range(of: "‸")
        let text = (before as NSString).replacingCharacters(in: caret, with: "")
        let (edit, start) = MarkdownTable.insertion(below: NSRange(location: caret.location, length: 0), in: text as NSString)
        let result = try applying(edit, to: text)
        let caretAfter = try #require(edit.caret)
        #expect((result as NSString).replacingCharacters(in: NSRange(location: caretAfter, length: 0), with: "‸") == after)
        let table = try self.table(result)
        #expect(table.range.location == start)
        // The editor's grid over the table starts there too, so the first cell can take the keyboard.
        #expect(LivePreview.analyze(result).renderedTables.first?.range.location == start)
        #expect(table.quoteDepth == (after.contains("> > |") ? 2 : 1))
        #expect(table.columnCount == 2 && table.rowCount == 2)
    }

    /// The editor draws a table in a quote only inside a callout, so anywhere else the table goes under the quote,
    /// where it shows as a grid.
    @Test(arguments: [
        ("> um‸", "> um\n\n|     |     |\n| --- | --- |\n|     |     |\n‸"),
        ("> um‸\n> dois", "> um\n\n|     |     |\n| --- | --- |\n|     |     |\n‸\n> dois"),
        ("> um\n> ‸\n> dois", "> um\n> \n\n|     |     |\n| --- | --- |\n|     |     |\n‸\n> dois"),
        ("> > fundo‸", "> > fundo\n\n|     |     |\n| --- | --- |\n|     |     |\n‸"),
        ("> um‸\n\nFim", "> um\n\n|     |     |\n| --- | --- |\n|     |     |\n‸\nFim"),
        ("> fora\n> > [!tip] T\n> > um‸", "> fora\n> > [!tip] T\n> > um\n\n|     |     |\n| --- | --- |\n|     |     |\n‸"),
        ("- > [!note] T\n  > um‸", "- > [!note] T\n  > um\n\n|     |     |\n| --- | --- |\n|     |     |\n‸"),
    ])
    func putsAnEmptyTableUnderAPlainQuote(before: String, after: String) throws {
        let caret = (before as NSString).range(of: "‸")
        let text = (before as NSString).replacingCharacters(in: caret, with: "")
        let (edit, start) = MarkdownTable.insertion(below: NSRange(location: caret.location, length: 0), in: text as NSString)
        let result = try applying(edit, to: text)
        let caretAfter = try #require(edit.caret)
        #expect((result as NSString).replacingCharacters(in: NSRange(location: caretAfter, length: 0), with: "‸") == after)
        #expect(LivePreview.analyze(result).renderedTables.first?.range.location == start)
    }

    /// Selected text stays, and the table goes under the line where the selection ends.
    @Test(arguments: [
        ("Comprar «pão e leite» hoje", "Comprar pão e leite hoje\n\n|     |     |\n| --- | --- |\n|     |     |\n"),
        ("um «dois\ntr»ês\nquatro", "um dois\ntrês\n\n|     |     |\n| --- | --- |\n|     |     |\n\nquatro"),
        ("«um\n»dois\n", "um\n\n|     |     |\n| --- | --- |\n|     |     |\n\ndois\n"),
    ])
    func insertsAnEmptyTableUnderASelection(before: String, after: String) throws {
        let start = (before as NSString).range(of: "«").location
        let text = before.replacingOccurrences(of: "«", with: "").replacingOccurrences(of: "»", with: "")
        let end = (before.replacingOccurrences(of: "«", with: "") as NSString).range(of: "»").location
        let (edit, _) = MarkdownTable.insertion(below: NSRange(location: start, length: end - start), in: text as NSString)
        #expect(try applying(edit, to: text) == after)
    }
}
