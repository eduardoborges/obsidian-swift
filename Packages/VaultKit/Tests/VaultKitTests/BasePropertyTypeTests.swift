import Foundation
import Testing
@testable import VaultKit

/// How a property's quoted values read: as a date when shaped like one, and as the type `.obsidian/types.json`
/// gives a number or checkbox property.
@Suite struct BasePropertyTypeTests {
    let types: [String: PropertyType] = [
        "due": .date, "start": .dateTime, "price": .number, "done": .checkbox, "soon": .date, "blank": .number, "title": .text,
    ]
    let frontmatter = """
    due: '2026-11-01'
    start: "2026-11-01T14:30"
    price: '12.5'
    done: 'true'
    soon: 'next week'
    blank: ''
    title: '2026-11-01'
    other: '42'
    """

    func row(_ record: BaseRecord, types: [String: PropertyType]? = nil) -> RowEvaluation {
        let query = BaseQuery(base: try! BaseFile.parse(""), basePath: "", records: [record], resolver: LinkResolver(tree: []), types: types ?? self.types)
        return RowEvaluation(query: query, record: query.records[0])
    }

    @Test(arguments: testZones) func readsQuotedValuesAsTheirDeclaredType(zone: String) {
        inZone(zone) {
            let row = row(note(frontmatter))
            #expect(row.evaluate(#"due.isType("date")"#) == .bool(true))
            #expect(row.evaluate("due.toString()") == .string("2026-11-01"))
            #expect(row.evaluate(#"start.format("YYYY-MM-DD HH:mm")"#) == .string("2026-11-01 14:30"))
            #expect(row.evaluate("price + 1") == .number(13.5))
            #expect(row.evaluate("done") == .bool(true))
            #expect(row.column("due") == .date(instant("2026-11-01", in: zone)))
        }
    }

    @Test func leavesOtherValuesAsTheyAre() {
        let row = row(note(frontmatter))
        #expect(row.evaluate("soon") == .string("next week"))
        #expect(row.evaluate("blank") == .string(""))
        #expect(row.evaluate("other") == .string("42"))
    }

    /// Obsidian reads text shaped like a date as a date in any property, whatever types.json says.
    @Test(arguments: testZones) func readsDateTextAsADateInAnyProperty(zone: String) {
        inZone(zone) {
            let record = note("""
            title: '2026-11-01'
            start: 2026-11-01T14:30
            list: ['2026-11-02', 'texto']
            nested: {when: '2026-11-03 09:15'}
            loose: '2026-11-1'
            spaced: ' 2026-11-01'
            tags: ['2026-11-04']
            """)
            let row = row(record, types: [:])
            #expect(row.evaluate("title.year") == .number(2026))
            #expect(row.evaluate("title.toString()") == .string("2026-11-01"))
            #expect(row.evaluate("start.hour") == .number(14))
            #expect(row.evaluate("list[0].day") == .number(2))
            #expect(row.evaluate("list[1]") == .string("texto"))
            #expect(row.evaluate("nested.when.minute") == .number(15))
            #expect(row.evaluate("loose") == .string("2026-11-1"))
            #expect(row.evaluate("spaced") == .string(" 2026-11-01"))
            #expect(row.evaluate("tags") == .list([.string("2026-11-04")]))
            #expect(self.row(note(frontmatter)).evaluate("title.toString()") == .string("2026-11-01"))
        }
    }

    @Test func keepsTheTypesForNotesTheAppWrites() {
        let query = BaseQuery(base: try! BaseFile.parse(""), basePath: "", records: [note("price: '1'")], resolver: LinkResolver(tree: []), types: types)
        query.replace(note("price: '2'"))
        #expect(query.records[0].properties["price"] == .number(2))
        #expect(query.with(try! BaseFile.parse("")).records[0].properties["price"] == .number(2))
    }
}
