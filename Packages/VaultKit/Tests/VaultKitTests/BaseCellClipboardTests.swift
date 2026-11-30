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
        let copied = table.copiedText(selection(rows: 0...2, columns: 0...4))
        #expect(copied.tabSeparated == """
            Duna\t[[Frank Herbert|Herbert]]\t680\tficcao, classico\t1360
            Sapiens\t"Yuval ""Noah"" Harari"\t464\thistoria\t928
            Vazio\t\t\t\t
            """)
    }

    @Test func copiesAMarkdownTableWithTheTitles() {
        #expect(table.copiedText(selection(rows: 0...1, columns: 1...2)).markdown == """
            | Autor | Páginas |
            | --- | --- |
            | [[Frank Herbert\\|Herbert]] | 680 |
            | Yuval "Noah" Harari | 464 |
            """)
    }

    @Test func copiesTheActiveCellOnItsOwn() {
        #expect(table.copiedText(BaseCellSelection(Position(row: 1, column: 2))).tabSeparated == "464")
    }

    // MARK: Reading the clipboard

    @Test func readsTabSeparatedValuesAsSpreadsheetsWriteThem() {
        #expect(BaseCellClipboard.cells(fromTabSeparated: "a\tb\nc\td\n") == [["a", "b"], ["c", "d"]])
        #expect(BaseCellClipboard(text: "a\tb\r\nc\td\r\n").cells == [["a", "b"], ["c", "d"]])
        #expect(BaseCellClipboard.cells(fromTabSeparated: "\"x\ty\"\t\"say \"\"hi\"\"\"\n\"two\nlines\"\t") == [
            ["x\ty", "say \"hi\""], ["two\nlines", ""],
        ])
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

    @Test func addsAValueToTheEndOfAList() {
        let paste = table.pasting(BaseCellClipboard(text: "#novo"), on: selection(rows: 0...2, columns: 3...3), types: types, canWrite: canWrite)
        #expect(paste.writes == [
            BaseCellWrite(path: "Duna.md", key: "tags", value: .list([.string("ficcao"), .string("classico"), .string("novo")])),
            BaseCellWrite(path: "Sapiens.md", key: "tags", value: .list([.string("historia"), .string("novo")])),
            BaseCellWrite(path: "Vazio.md", key: "tags", value: .list([.string("novo")])),
        ])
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

    /// A block, a single column and a single cell, each with a quote that the copy has to quote.
    @Test(arguments: [(0...1, 0...4), (0...1, 1...1), (1...1, 1...1)])
    func pastingWhatWasCopiedChangesNothing(rows: ClosedRange<Int>, columns: ClosedRange<Int>) {
        let block = selection(rows: rows, columns: columns)
        let copied = table.copiedText(block).tabSeparated
        let paste = table.pasting(BaseCellClipboard(text: copied, onRows: rows.count), on: block, types: types, canWrite: canWrite)
        #expect(!paste.writes.isEmpty)
        for write in paste.writes {
            let row = table.rows.first { $0.item.path == write.path }!
            let column = table.columns.firstIndex { $0.key == write.key }!
            #expect(row.cells[column] == write.value, "\(write.key) of \(write.path)")
        }
        #expect(paste.problems.isEmpty)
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
