import Foundation
import Testing
@testable import VaultKit

/// Copying cells from a base's table, pasting on them and clearing them, as Obsidian's table does.
@Suite struct BaseCellClipboardTests {
    typealias Position = BaseCellSelection.Position

    static func note(_ name: String) -> VaultItem {
        VaultItem(url: URL(filePath: "/v/\(name).md"), path: "\(name).md", kind: .note)
    }

    let table = BaseTable(
        columns: [
            .init(key: "file.name", title: "Name"), .init(key: "autor", title: "Autor"),
            .init(key: "paginas", title: "Páginas"), .init(key: "tags", title: "tags"), .init(key: "formula.dobro", title: "dobro"),
        ],
        rows: [
            .init(item: note("Duna"), cells: [
                .string("Duna.md"), .link(BaseLink(target: "Frank Herbert", display: .text("Herbert"))), .number(680),
                .list([.string("ficcao"), .string("classico")]), .number(1360),
            ], readOnlyKeys: []),
            .init(item: note("Sapiens"), cells: [
                .string("Sapiens.md"), .string("Yuval \"Noah\" Harari"), .number(464), .list([.string("historia")]), .number(928),
            ], readOnlyKeys: []),
            .init(item: note("Vazio"), cells: [.string("Vazio.md"), .null, .null, .null, .error("no")], readOnlyKeys: ["paginas"]),
        ],
        groups: nil, summaries: [nil, nil, nil, nil, nil], problems: []
    )
    let types: [String: PropertyType] = ["autor": .text, "paginas": .number, "tags": .tags]
    let canWrite: (BaseTable.Row, BaseTable.Column) -> Bool = { row, column in !row.readOnlyKeys.contains(column.key) }

    func selection(rows: ClosedRange<Int>, columns: ClosedRange<Int>) -> BaseCellSelection {
        BaseCellSelection(active: Position(row: rows.lowerBound, column: columns.lowerBound), rows: rows, columns: columns)
    }

    // MARK: Copy

    @Test func copiesTabSeparatedValuesWithoutTheTitles() {
        let copied = table.copying(selection(rows: 0...2, columns: 0...4))
        #expect(copied.tabSeparated == """
            Duna\t[[Frank Herbert|Herbert]]\t680\tficcao, classico\t1360
            Sapiens\t"Yuval ""Noah"" Harari"\t464\thistoria\t928
            Vazio\t\t\t\t
            """)
    }

    @Test func copiesAMarkdownTableWithTheTitles() {
        #expect(table.copying(selection(rows: 0...1, columns: 1...2)).markdown == """
            | Autor | Páginas |
            | --- | --- |
            | [[Frank Herbert\\|Herbert]] | 680 |
            | Yuval "Noah" Harari | 464 |
            """)
    }

    @Test func copiesTheActiveCellOnItsOwn() {
        #expect(table.copying(BaseCellSelection(Position(row: 1, column: 2))).tabSeparated == "464")
    }

    // MARK: Reading the clipboard

    @Test func readsTabSeparatedValuesAsSpreadsheetsWriteThem() {
        #expect(BaseCellClipboard.cells(fromTabSeparated: "a\tb\nc\td\n") == [["a", "b"], ["c", "d"]])
        #expect(BaseCellClipboard(text: "a\tb\r\nc\td\r\n").cells == [["a", "b"], ["c", "d"]])
        #expect(BaseCellClipboard.cells(fromTabSeparated: "\"x\ty\"\t\"say \"\"hi\"\"\"\n\"two\nlines\"\t") == [
            ["x\ty", "say \"hi\""], ["two\nlines", ""],
        ])
    }

    @Test func readsQuotesOnlyAroundAWholeField() {
        // A quote that never closes is the text's own, so the lines after it are still rows.
        #expect(BaseCellClipboard(text: "\"abc\ndef\nghi", onRows: 3).cells == [["\"abc"], ["def"], ["ghi"]])
        #expect(BaseCellClipboard.cells(fromTabSeparated: "\"Dune\" by Herbert\t1965") == [["\"Dune\" by Herbert", "1965"]])
        #expect(BaseCellClipboard.cells(fromTabSeparated: "\"a\"\"b\"\tc") == [["a\"b", "c"]])
    }

    @Test func readsLinesAsRowsOnlyOnASelectionOfRows() {
        #expect(BaseCellClipboard(text: "a\nb\n", onRows: 3).cells == [["a"], ["b"]])
        #expect(BaseCellClipboard(text: "a\nb", onRows: 1).cells == nil)
        #expect(BaseCellClipboard(text: "a", onRows: 3).cells == nil)
        // An empty cell in a copied column keeps the rows below it in place.
        #expect(BaseCellClipboard(text: "a\n\nb", onRows: 3).cells == [["a"], [""], ["b"]])
    }

    // MARK: Paste

    @Test func pastesATableFromTheActiveCell() {
        let paste = table.pasting(
            BaseCellClipboard(text: "Ana\t12\nBia\t30"), on: BaseCellSelection(Position(row: 0, column: 1)), types: types, canWrite: canWrite
        )
        #expect(paste.writes == [
            BaseCellWrite(path: "Duna.md", key: "autor", value: .string("Ana")),
            BaseCellWrite(path: "Duna.md", key: "paginas", value: .number(12)),
            BaseCellWrite(path: "Sapiens.md", key: "autor", value: .string("Bia")),
            BaseCellWrite(path: "Sapiens.md", key: "paginas", value: .number(30)),
        ])
        #expect(paste.selection.rows == 0...1)
        #expect(paste.selection.columns == 1...2)
        #expect(paste.problems.isEmpty)
    }

    @Test func fillsTheSelectionWithOneValue() {
        let paste = table.pasting(BaseCellClipboard(text: "99"), on: selection(rows: 0...2, columns: 2...2), types: types, canWrite: canWrite)
        // The third row's pages are read-only.
        #expect(paste.writes.map(\.path) == ["Duna.md", "Sapiens.md"])
        #expect(paste.writes.allSatisfy { $0.value == .number(99) })
    }

    @Test func repeatsARowDownTheSelection() {
        let paste = table.pasting(
            BaseCellClipboard(text: "X\t1", onRows: 2), on: selection(rows: 0...1, columns: 1...2), types: types, canWrite: canWrite
        )
        #expect(paste.writes.map(\.value) == [.string("X"), .number(1), .string("X"), .number(1)])
    }

    @Test func pastesLinesDownAColumn() {
        let paste = table.pasting(
            BaseCellClipboard(text: "Ana\nBia\n", onRows: 3), on: selection(rows: 0...2, columns: 1...1), types: types, canWrite: canWrite
        )
        // Two lines on three rows: the third gets nothing.
        #expect(paste.writes.map(\.value) == [.string("Ana"), .string("Bia")])
    }

    /// Text from elsewhere that ends with a line break, like a column copied down to an empty cell, gives its rows
    /// and leaves the rest alone rather than repeating its one row.
    @Test func doesNotRepeatLinesThatEndWithALineBreak() {
        let paste = table.pasting(BaseCellClipboard(text: "X\n", onRows: 3), on: selection(rows: 0...2, columns: 1...1), types: types, canWrite: canWrite)
        #expect(paste.writes == [BaseCellWrite(path: "Duna.md", key: "autor", value: .string("X"))])
    }

    @Test func addsAValueToTheEndOfAList() {
        let paste = table.pasting(BaseCellClipboard(text: "#novo"), on: selection(rows: 0...2, columns: 3...3), types: types, canWrite: canWrite)
        #expect(paste.writes == [
            BaseCellWrite(path: "Duna.md", key: "tags", value: .list([.string("ficcao"), .string("classico"), .string("novo")])),
            BaseCellWrite(path: "Sapiens.md", key: "tags", value: .list([.string("historia"), .string("novo")])),
            BaseCellWrite(path: "Vazio.md", key: "tags", value: .list([.string("novo")])),
        ])
    }

    @Test func addsTextFromElsewhereToAListAsOneItem() {
        let paste = table.pasting(BaseCellClipboard(text: "Smith, John"), on: selection(rows: 0...0, columns: 3...3), types: types, canWrite: canWrite)
        #expect(paste.writes == [
            BaseCellWrite(path: "Duna.md", key: "tags", value: .list([.string("ficcao"), .string("classico"), .string("Smith, John")])),
        ])
    }

    @Test func writesNothingWhereTheValueIsAlreadyThere() {
        let paste = table.pasting(BaseCellClipboard(text: "680"), on: selection(rows: 0...0, columns: 2...2), types: types, canWrite: canWrite)
        #expect(paste.writes.isEmpty)
        #expect(paste.reachesWritableCell)
    }

    @Test func writesOnlyNoteProperties() {
        let paste = table.pasting(
            BaseCellClipboard(text: "a\tb\tc\td\te"), on: BaseCellSelection(Position(row: 1, column: 0)), types: types, canWrite: canWrite
        )
        #expect(paste.writes.map(\.key) == ["autor", "tags"])
        // Text that isn't a number leaves the pages alone and says why.
        #expect(paste.problems.count == 1)
        #expect(paste.selection.columns == 0...4)
    }

    @Test func stopsAtTheEdgeOfTheTable() {
        let paste = table.pasting(
            BaseCellClipboard(text: "1\t2\t3\n4\t5\t6"), on: BaseCellSelection(Position(row: 2, column: 3)), types: types, canWrite: canWrite
        )
        #expect(paste.selection.rows == 2...2)
        #expect(paste.selection.columns == 3...4)
        #expect(paste.writes == [BaseCellWrite(path: "Vazio.md", key: "tags", value: .list([.string("1")]))])
    }

    /// Shift-Down and Shift-Right leave the active cell at the far corner of the block. A table of values still
    /// pastes from the block's top left, and the selection becomes the cells it covers.
    @Test(arguments: [(1, 2), (1, 1), (0, 2)])
    func pastesOnABlockFromItsTopLeft(activeRow: Int, activeColumn: Int) {
        let block = BaseCellSelection(active: Position(row: activeRow, column: activeColumn), rows: 0...1, columns: 1...2)
        let paste = table.pasting(BaseCellClipboard(text: "Ana\t12\nBia\t30", onRows: 2), on: block, types: types, canWrite: canWrite)
        #expect(paste.writes == [
            BaseCellWrite(path: "Duna.md", key: "autor", value: .string("Ana")),
            BaseCellWrite(path: "Duna.md", key: "paginas", value: .number(12)),
            BaseCellWrite(path: "Sapiens.md", key: "autor", value: .string("Bia")),
            BaseCellWrite(path: "Sapiens.md", key: "paginas", value: .number(30)),
        ])
        #expect(paste.selection.rows == 0...1)
        #expect(paste.selection.columns == 1...2)

        let wider = table.pasting(BaseCellClipboard(text: "Ana\t12\t#a\nBia\t30\t#b", onRows: 2), on: block, types: types, canWrite: canWrite)
        #expect(wider.selection.rows == 0...1)
        #expect(wider.selection.columns == 1...3)
    }

    /// A block, a single column and a single cell with a quote that the copy has to quote, a list on its own, and a
    /// column whose last cell is empty, which copies as text that ends with a line break.
    @Test(arguments: [(0...1, 0...4), (0...1, 1...1), (1...1, 1...1), (0...0, 3...3), (1...2, 1...1), (0...2, 1...3)])
    func pastingWhatWasCopiedChangesNothing(rows: ClosedRange<Int>, columns: ClosedRange<Int>) {
        let block = selection(rows: rows, columns: columns)
        let copy = table.copying(block)
        let paste = table.pasting(
            BaseCellClipboard(text: copy.tabSeparated, onRows: rows.count, copy: copy), on: block, types: types, canWrite: canWrite
        )
        #expect(paste.reachesWritableCell)
        #expect(paste.writes == [])
        #expect(paste.problems.isEmpty)
        #expect(paste.selection.rows == rows)
        #expect(paste.selection.columns == columns)
    }

    @Test func pastesACopiedListInPlaceOfAnother() {
        let copy = table.copying(selection(rows: 0...0, columns: 3...3))
        #expect(copy.tabSeparated == "ficcao, classico")
        let paste = table.pasting(
            BaseCellClipboard(text: copy.tabSeparated, copy: copy), on: selection(rows: 1...1, columns: 3...3), types: types, canWrite: canWrite
        )
        #expect(paste.writes == [BaseCellWrite(path: "Sapiens.md", key: "tags", value: .list([.string("ficcao"), .string("classico")]))])
    }

    @Test func pastesAListItemWithACommaAsItWas() {
        let authors = BaseTable(
            columns: [.init(key: "autores", title: "Autores"), .init(key: "ano", title: "Ano")],
            rows: [
                .init(item: Self.note("A"), cells: [.list([.string("Smith, John"), .string("Ana")]), .number(2001)], readOnlyKeys: []),
                .init(item: Self.note("B"), cells: [.list([.string("Bia")]), .number(2002)], readOnlyKeys: []),
            ],
            groups: nil, summaries: [nil, nil], problems: []
        )
        let block = selection(rows: 0...1, columns: 0...1)
        let copy = authors.copying(block)
        #expect(copy.tabSeparated == "Smith, John, Ana\t2001\nBia\t2002")
        let back = authors.pasting(BaseCellClipboard(text: copy.tabSeparated, onRows: 2, copy: copy), on: block, types: [:], canWrite: canWrite)
        #expect(back.writes == [])
        let below = authors.pasting(
            BaseCellClipboard(text: copy.tabSeparated, copy: copy), on: BaseCellSelection(Position(row: 1, column: 0)), types: [:],
            canWrite: canWrite
        )
        // The table ends after one row, so only the copy's first row lands.
        #expect(below.writes == [
            BaseCellWrite(path: "B.md", key: "autores", value: .list([.string("Smith, John"), .string("Ana")])),
            BaseCellWrite(path: "B.md", key: "ano", value: .number(2001)),
        ])
    }

    /// A value the app can't write back exactly, like a nested object, pastes as its text, and so does a formula.
    @Test func copiesOnlyValuesItCanWriteBack() {
        #expect(table.copying(selection(rows: 2...2, columns: 1...4)).values == [[.null, nil, .null, nil]])
    }

    @Test func readsTextThatIsNotTheLastCopy() {
        let copy = table.copying(selection(rows: 0...0, columns: 3...3))
        #expect(BaseCellClipboard(text: copy.tabSeparated, copy: copy).values != nil)
        #expect(BaseCellClipboard(text: "ficcao", copy: copy).values == nil)
        #expect(BaseCellClipboard(text: copy.tabSeparated).values == nil)
    }

    @Test func unquotesOnlyWhatCopyingQuoted() {
        #expect(BaseCellClipboard(text: "\"say \"\"hi\"\"\"").text == "say \"hi\"")
        #expect(BaseCellClipboard(text: "\"two\nlines\"").text == "two\nlines")
        // Quotes around text that didn't need them are the text's own.
        #expect(BaseCellClipboard(text: "\"hi\"").text == "\"hi\"")
        #expect(BaseCellClipboard(text: "\"a\" and \"b\"").text == "\"a\" and \"b\"")
    }

    // MARK: Clear

    @Test func clearsTheFilledNoteProperties() {
        let writes = table.clearing(selection(rows: 0...2, columns: 0...4), canWrite: canWrite)
        #expect(writes.map { "\($0.path) \($0.key)" } == [
            "Duna.md autor", "Duna.md paginas", "Duna.md tags", "Sapiens.md autor", "Sapiens.md paginas", "Sapiens.md tags",
        ])
        #expect(writes.allSatisfy { $0.value == .null })
    }
}
