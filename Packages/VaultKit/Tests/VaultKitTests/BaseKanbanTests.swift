import Foundation
import Testing
@testable import VaultKit

/// Kanban boards over the books in the sample vault: Clean Code (no rating), Duna (5), Neuromancer (3), O Hobbit
/// (4) and Sapiens (4).
@Suite struct BaseKanbanTests {
    let tree = try! VaultScanner.scan(sampleVault)

    func board(_ view: String, search: String = "") throws -> BaseKanban {
        let base = try BaseFile.parse("""
            filters: 'file.inFolder("Leituras") && tipo == "livro"'
            formulas:
              lidos: 'if(lido, "sim", "não")'
            views:
              - type: kanban
                name: K
                order: [file.name, autor]
            \(view.split(separator: "\n").map { "    " + $0 }.joined(separator: "\n"))
            """)
        let query = BaseQuery(base: base, basePath: "K.base", records: tree.allFiles.map(BaseRecord.load), resolver: LinkResolver(tree: tree))
        let table = query.table(for: base.views[0], search: search)
        return BaseKanban(table: table, view: base.views[0], unsearched: search.isEmpty ? nil : query.table(for: base.views[0]))
    }

    func layout(_ board: BaseKanban) -> [String] {
        board.columns.map { "\($0.value.isEmpty ? "∅" : $0.value.text): \($0.rows.map(\.item.name).joined(separator: ", "))" }
    }

    @Test func putsTheColumnWithoutAValueFirst() throws {
        #expect(layout(try board("groupBy:\n  property: nota")) == ["∅: Clean Code", "3: Neuromancer", "4: O Hobbit, Sapiens", "5: Duna"])
        #expect(layout(try board("groupBy:\n  property: nota\n  direction: DESC")) == ["∅: Clean Code", "5: Duna", "4: O Hobbit, Sapiens", "3: Neuromancer"])
        // Without files that lack a value, there's no such column.
        #expect(layout(try board("groupBy:\n  property: lido")) == ["false: Clean Code, Sapiens", "true: Duna, Neuromancer, O Hobbit"])
    }

    @Test func followsAManualOrder() throws {
        let board = try board("groupBy:\n  property: nota\ngroupOrder: [5, null, 7, 3]")
        // A column no card is in yet still shows, and 4 isn't listed, so it's hidden.
        #expect(layout(board) == ["5: Duna", "∅: Clean Code", "7: ", "3: Neuromancer"])
        #expect(board.columns[2].value == .string("7"))
    }

    @Test func keepsItsColumnsWhileSearching() throws {
        #expect(layout(try board("groupBy:\n  property: nota", search: "duna")) == ["∅: ", "3: ", "4: ", "5: Duna"])
        #expect(layout(try board("groupBy:\n  property: nota\ngroupOrder: [4, 5]", search: "sapiens")) == ["4: Sapiens", "5: "])
    }

    @Test func hasNoColumnsWithoutGroupBy() throws {
        let board = try board("sort:\n  - property: nota")
        #expect(board.columns.isEmpty)
        #expect(board.grouping == .none)
        #expect(!board.canEdit)
    }

    @Test func letsOnlyPropertiesAndFoldersBeDragged() throws {
        #expect(try board("groupBy:\n  property: nota").grouping == .property("nota"))
        #expect(try board("groupBy:\n  property: note.nota").grouping == .property("nota"))
        #expect(try board("groupBy:\n  property: file.folder").grouping == .folder)
        #expect(try board("groupBy:\n  property: formula.lidos").grouping == .readOnly)
        #expect(try board("groupBy:\n  property: file.ext").grouping == .readOnly)
        #expect(try !board("groupBy:\n  property: formula.lidos").canEdit)
        #expect(try board("groupBy:\n  property: file.folder").canEdit)
    }

    @Test func movesOnlyCardsItCanWrite() throws {
        let note = VaultItem(url: URL(filePath: "/v/A.md"), path: "A.md", kind: .note)
        let image = VaultItem(url: URL(filePath: "/v/a.png"), path: "a.png", kind: .attachment)
        let byRating = try board("groupBy:\n  property: nota")
        #expect(byRating.canMove(BaseTable.Row(item: note, cells: [], readOnlyKeys: [])))
        #expect(!byRating.canMove(BaseTable.Row(item: note, cells: [], readOnlyKeys: ["nota"])))
        #expect(!byRating.canMove(BaseTable.Row(item: image, cells: [], readOnlyKeys: [])))
        #expect(try board("groupBy:\n  property: file.folder").canMove(BaseTable.Row(item: image, cells: [], readOnlyKeys: [])))
        #expect(try !board("groupBy:\n  property: formula.lidos").canMove(BaseTable.Row(item: note, cells: [], readOnlyKeys: [])))
        #expect(byRating.column(holding: "Leituras/Sapiens.md")?.value == .number(4))
    }

    @Test func writesAColumnsValueAsThePropertysType() {
        #expect(BaseKanban.propertyValue(for: .number(4), type: .number) == .number(4))
        // A column only `groupOrder` names holds text.
        #expect(BaseKanban.propertyValue(for: .string("4"), type: .number) == .number(4))
        #expect(BaseKanban.propertyValue(for: .string("true"), type: .checkbox) == .bool(true))
        #expect(BaseKanban.propertyValue(for: .string("2026-11-01"), type: .date) == BaseDates.parse("2026-11-01").map(BaseValue.date))
        #expect(BaseKanban.propertyValue(for: .string("4 stars"), type: .number) == .string("4 stars"))
        #expect(BaseKanban.propertyValue(for: .string("todo"), type: nil) == .string("todo"))
        #expect(BaseKanban.propertyValue(for: .string("[[Duna]]"), type: .text) == .link(BaseLink(WikiLink(target: "Duna"))))
        // A list property gets a list.
        #expect(BaseKanban.propertyValue(for: .string("ficcao"), type: .tags) == .list([.string("ficcao")]))
        #expect(BaseKanban.propertyValue(for: .number(3), type: .list) == .list([.number(3)]))
        #expect(BaseKanban.propertyValue(for: .list([.string("a")]), type: .list) == .list([.string("a")]))
        // The column of files without a value takes the property out.
        #expect(BaseKanban.propertyValue(for: .null, type: .number) == nil)
    }

    @Test func movesFilesToTheirColumnsFolder() {
        #expect(BaseKanban.folder(for: .string("Leituras/2026")) == "Leituras/2026")
        #expect(BaseKanban.folder(for: .string("/")) == "")
        #expect(BaseKanban.folder(for: .null) == nil)
        #expect(BaseKanban.folder(for: .number(3)) == nil)
    }

    /// Obsidian calls the vault's own folder `/`, so its files get a `/` column, which a `groupOrder` written in
    /// Obsidian names and a column drag here writes back.
    @Test func givesTheVaultsOwnFolderASlashColumn() throws {
        let vault = try TemporaryVault(["Root.md": "", "A/x.md": "", "A/y.md": "", "B/z.md": ""])
        let tree = try vault.tree()
        func board(_ settings: String) throws -> BaseKanban {
            let base = try BaseFile.parse("views:\n  - type: kanban\n    name: K\n    groupBy:\n      property: file.folder\n" + settings)
            let query = BaseQuery(base: base, basePath: "K.base", records: tree.allFiles.map(BaseRecord.load), resolver: LinkResolver(tree: tree))
            return BaseKanban(table: query.table(for: base.views[0]), view: base.views[0])
        }
        let byFolder = try board("")
        #expect(layout(byFolder) == ["/: Root", "A: x, y", "B: z"])
        #expect(byFolder.groupOrder(moving: 0, to: 2) == [.string("A"), .string("B"), .string("/")])
        #expect(byFolder.groupOrder(hiding: 1) == [.string("/"), .string("B")])
        #expect(BaseKanban.folder(for: byFolder.columns[0].value) == "")

        let ordered = try board("    groupOrder: [\"/\", A]\n")
        #expect(layout(ordered) == ["/: Root", "A: x, y"])
    }

    @Test func ordersColumnsByHand() throws {
        let board = try board("groupBy:\n  property: nota")
        #expect(board.groupOrder(moving: 0, to: 2) == [.number(3), .number(4), .null, .number(5)])
        #expect(board.groupOrder(moving: 3, to: 0) == [.number(5), .null, .number(3), .number(4)])
        #expect(board.groupOrder(moving: 1, to: 1) == nil)
        #expect(board.groupOrder(moving: 1, to: 4) == nil)
        #expect(board.groupOrder(hiding: 0) == [.number(3), .number(4), .number(5)])
        #expect(layout(board.ordered(by: ["5", ""])) == ["5: Duna", "∅: Clean Code", "3: Neuromancer", "4: O Hobbit, Sapiens"])
    }
}

@Suite struct BaseListItemTests {
    func row(_ name: String, _ cells: [BaseValue]) -> BaseTable.Row {
        BaseTable.Row(item: VaultItem(url: URL(filePath: "/v/\(name).md"), path: "\(name).md", kind: .note), cells: cells, readOnlyKeys: [])
    }

    @Test func showsTheValuesThatArentEmpty() {
        let rows = [
            row("A", [.string("A.md"), .string(""), .number(3)]),
            row("B", [.null, .string(""), .list([])]),
            row("C", [.string("C.md"), .string("x"), .null]),
        ]
        let items = BaseFile.View.Layout().listItems(rows)
        #expect(items.map(\.row.item.name) == ["A", "C"])
        #expect(items.map(\.cells) == [[0, 2], [0, 1]])
        // The row with nothing to show takes no number.
        #expect(items.map(\.number) == [1, 2])
    }

    @Test func skipsARowWithoutItsFirstValueWhenIndenting() throws {
        let rows = [row("A", [.null, .string("x")]), row("B", [.string("B"), .null, .string("y")])]
        #expect(BaseFile.View.Layout().listItems(rows).map(\.cells) == [[1], [0, 2]])
        let indented = try BaseFile.parse("views:\n  - type: list\n    indentProperties: true\n").views[0].layout
        let items = indented.listItems(rows)
        #expect(items.map(\.row.item.name) == ["B"])
        #expect(items.map(\.number) == [1])
    }
}
