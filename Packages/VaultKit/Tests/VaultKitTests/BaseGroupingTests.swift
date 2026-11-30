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
}
