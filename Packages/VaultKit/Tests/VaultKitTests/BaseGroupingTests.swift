import Foundation
import Testing
@testable import VaultKit

/// `sort` and `groupBy` over the books in the sample vault: Clean Code (431 pages, no rating, unread),
/// Duna (680, 5, read), Neuromancer (271, 3, read), O Hobbit (310, 4, read) and Sapiens (464, 4, unread).
@Suite struct BaseGroupingTests {
    let tree = try! VaultScanner.scan(sampleVault)

    func table(_ view: String) throws -> BaseTable {
        let base = try BaseFile.parse("""
            filters: 'file.inFolder("Leituras") && tipo == "livro"'
            views:
              - type: table
                name: T
                order: [file.name, paginas, nota]
                summaries:
                  paginas: Sum
            \(view.split(separator: "\n").map { "    " + $0 }.joined(separator: "\n"))
            """)
        let query = BaseQuery(base: base, basePath: "T.base", records: tree.allFiles.map(BaseRecord.load), resolver: LinkResolver(tree: tree))
        return query.table(for: base.views[0])
    }

    @Test func readsSortAndGroupBy() throws {
        let base = try BaseFile.parse("""
            views:
              - type: table
                sort:
                  - property: note.paginas
                    direction: desc
                  - property: file.name
                groupBy:
                  property: formula.mes
                  direction: DESC
            """)
        #expect(base.views[0].sort == [.init(property: "paginas", ascending: false), .init(property: "file.name", ascending: true)])
        #expect(base.views[0].groupBy == .init(property: "formula.mes", ascending: false))
    }

    @Test func sortsByEachPropertyInTurn() throws {
        #expect(try table("sort:\n  - property: paginas\n    direction: DESC").rows.map(\.item.name)
            == ["Duna", "Sapiens", "Clean Code", "O Hobbit", "Neuromancer"])
        // Ties on the rating fall to the page count. The book without a rating goes last either way.
        let byRating = "sort:\n  - property: nota\n    direction: DESC\n  - property: paginas\n    direction: DESC"
        #expect(try table(byRating).rows.map(\.item.name) == ["Duna", "Sapiens", "O Hobbit", "Neuromancer", "Clean Code"])
        #expect(try table("sort:\n  - property: nota").rows.map(\.item.name)
            == ["Neuromancer", "O Hobbit", "Sapiens", "Duna", "Clean Code"])
    }

    @Test func limitsAfterSorting() throws {
        #expect(try table("limit: 2\nsort:\n  - property: paginas\n    direction: DESC").rows.map(\.item.name) == ["Duna", "Sapiens"])
    }

    @Test func showsAGroupsTotalsOnlyBesideOtherGroups() throws {
        #expect(try table("groupBy:\n  property: nota").showsGroupSummaries)
        // One group's totals are the summary bar's.
        #expect(try !table("groupBy:\n  property: tipo").showsGroupSummaries)
        #expect(try !table("sort:\n  - property: nota").showsGroupSummaries)
    }

    @Test func groupsRowsWithTheirOwnTotals() throws {
        let table = try table("groupBy:\n  property: nota\n  direction: ASC")
        let groups = try #require(table.groups)
        #expect(groups.map(\.value) == [.number(3), .number(4), .number(5), .null])
        #expect(groups.map { $0.rows.map(\.item.name) } == [["Neuromancer"], ["O Hobbit", "Sapiens"], ["Duna"], ["Clean Code"]])
        #expect(groups.map { $0.summaries[1]?.value } == [.number(271), .number(774), .number(680), .number(431)])
        #expect(table.rows.map(\.item.name) == ["Neuromancer", "O Hobbit", "Sapiens", "Duna", "Clean Code"])
        #expect(table.summaries[1]?.value == .number(2156))
    }

    @Test func sortsInsideEachGroup() throws {
        let table = try table("groupBy:\n  property: lido\n  direction: DESC\nsort:\n  - property: paginas")
        let groups = try #require(table.groups)
        #expect(groups.map(\.value.text) == ["true", "false"])
        #expect(groups.map { $0.rows.map(\.item.name) } == [["Neuromancer", "O Hobbit", "Duna"], ["Clean Code", "Sapiens"]])
        #expect(try self.table("limit: 10").groups == nil)
    }

    @Test func readsGroupOrder() throws {
        let base = try BaseFile.parse("""
            views:
              - type: kanban
                groupBy:
                  property: status
                  direction: ASC
                groupOrder:
                  - Planned
                  - null
                  - 3
                  - "[[Todo]]"
                  - true
              - type: table
                groupOrder: []
              - type: table
            """)
        // Each item keeps its type, as Obsidian reads it, and a link is a link.
        #expect(base.views[0].groupOrder == [.string("Planned"), .null, .number(3), .link(BaseLink(target: "Todo")), .bool(true)])
        #expect(base.views[1].groupOrder == [])
        #expect(base.views[2].groupOrder == nil)
    }

    /// Only the listed groups show, in the listed order, and `null` stands for the book without a rating.
    @Test func showsOnlyTheGroupsInGroupOrder() throws {
        let table = try table("groupBy:\n  property: nota\n  direction: ASC\ngroupOrder:\n  - 5\n  - null\n  - 3")
        let groups = try #require(table.groups)
        #expect(groups.map(\.value) == [.number(5), .null, .number(3)])
        #expect(groups.map { $0.rows.map(\.item.name) } == [["Duna"], ["Clean Code"], ["Neuromancer"]])
        // The hidden group's rows leave the count and the totals too.
        #expect(table.rows.map(\.item.name) == ["Duna", "Clean Code", "Neuromancer"])
        #expect(table.summaries[1]?.value == .number(680 + 431 + 271))
    }

    @Test func showsAListedGroupWithoutRows() throws {
        let table = try table("groupBy:\n  property: nota\ngroupOrder:\n  - 4\n  - 1\n  - 4")
        let groups = try #require(table.groups)
        // A value listed twice shows once.
        #expect(groups.map(\.value.text) == ["4", "1"])
        #expect(groups.map(\.rows.count) == [2, 0])
        #expect(groups[1].summaries[1]?.value == .number(0))
    }

    @Test func hidesEveryGroupForAnEmptyGroupOrder() throws {
        let table = try table("groupBy:\n  property: nota\ngroupOrder: []")
        #expect(table.groups?.isEmpty == true)
        #expect(table.rows.isEmpty)
    }

    /// Without `groupBy`, `groupOrder` has nothing to order.
    @Test func ignoresGroupOrderWithoutGroupBy() throws {
        let table = try table("groupOrder: [5]")
        #expect(table.groups == nil)
        #expect(table.rows.count == 5)
    }

    /// Hidden groups don't take the places the limit leaves.
    @Test func limitsAfterHidingGroups() throws {
        let table = try table("limit: 1\nsort:\n  - property: paginas\ngroupBy:\n  property: lido\ngroupOrder: [false]")
        #expect(table.rows.map(\.item.name) == ["Clean Code"])
    }
}
