import Foundation
import Testing
@testable import VaultKit

@Suite struct BaseNumberTests {
    @Test func readsNumbersLikeJavaScript() {
        let numbers: [(String, Double)] = [
            ("", 0), ("   ", 0), ("\n", 0), ("3.4", 3.4), (" 12 ", 12), ("-5", -5), ("+.5", 0.5), ("1e3", 1_000),
            ("0x1F", 31), ("0b101", 5), ("Infinity", .infinity),
        ]
        for (text, number) in numbers {
            #expect(evaluate("number(\"\(text)\")") == .number(number), "\(text)")
        }
        for text in ["abc", "1,5", "12px", "nan", "NaN", "inf", "0x1p3", "-0x10", "0x+1F", "0b-1", "0x", "1.2.3", "."] {
            #expect(evaluate("number(\"\(text)\")") == .error("\"\(text)\" isn't a number"), "\(text)")
        }
        #expect(evaluate("number(true)") == .number(1))
        #expect(evaluate("number(missing)") == .null)
        // Obsidian's number() refuses a duration, and `.milliseconds` reads its length.
        #expect(evaluate(#"number(duration("1d"))"#) == .error("A duration isn't a number"))
        #expect(evaluate("number([1])") == .error("A list isn't a number"))
        inZone("UTC") {
            #expect(evaluate(#"number(date("1970-01-02"))"#) == .number(86_400_000))
        }
    }

    @Test func turnsNaNIntoAnError() {
        #expect(evaluate("0 / 0") == .error("Can't use / on 0 and 0"))
        #expect(evaluate("(0 / 0).toFixed(2)") == .error("Can't use / on 0 and 0"))
        #expect(evaluate("5 % 0") == .error("Can't use % on 5 and 0"))
        #expect(evaluate("[1 / 0, -1 / 0].sum()") == .error("The sum isn't a number"))
        #expect(evaluate("(1 / 0).toFixed(2)") == .string("Infinity"))
        #expect(BaseValue(yaml: Double.nan) == .error("Not a number"))
        #expect(evaluate(#"(duration("1d") * (1 / 0)).days"#) == .error("The duration is too long"))
        #expect(evaluate(#"(duration("1h") * number("1e300") * number("1e300")).hours"#) == .error("The duration is too long"))
        // Obsidian reads a field from now to now plus the duration, and 10 billion days ends past any date.
        #expect(evaluate(#"(duration("1d") * 10000000000).days"#) == .error("The duration is too long"))
        #expect(evaluate(#"(duration("1d") * 10000000).days"#) == .number(10_000_000))
        // A value `map` can't read makes the whole list fail, rather than vanish from a total.
        #expect(evaluate(#"["1", "x", "3"].map(number(value)).sum()"#) == .error(#""x" isn't a number"#))
        #expect(evaluate(#"["1", "x"].filter(number(value) > 0)"#) == .error(#""x" isn't a number"#))
        // So does an item of a list written in the formula. In Obsidian it fails the whole formula.
        let duna = note("paginas: 680\nautor: Frank Herbert")
        #expect(evaluate("[paginas, number(autor)].sum()", on: duna) == .error(#""Frank Herbert" isn't a number"#))
        #expect(evaluate(#"[1, number("abc")].mean()"#) == .error(#""abc" isn't a number"#))
        #expect(evaluate(#"[1, [2, number("abc")]].flat()"#) == .error(#""abc" isn't a number"#))
        #expect(evaluate("[paginas, missing].sum()", on: duna) == .number(680))
    }

    /// Modeled on a real vault's bases: formulas print amounts as Brazilian reais, and a custom summary reads
    /// that text back as numbers to total it. A bill that isn't paid yet shows '' in the Paid column.
    static let reais = #"""
    summaries:
      Σ: if((values.map(number(value.replace("R$ ", "").replace(/\./g, "").replace(",", "."))).sum()) < 0, "-", "") + "R$ " + (values.map(number(value.replace("R$ ", "").replace(/\./g, "").replace(",", "."))).sum()).abs().floor().toString().replace(/\B(?=(\d{3})+(?!\d))/g, ".") + "," + (values.map(number(value.replace("R$ ", "").replace(/\./g, "").replace(",", "."))).sum()).abs().toFixed(2).slice(-2)
    formulas:
      amount: if(amount < 0, "-", "") + "R$ " + amount.abs().floor().toString().replace(/\B(?=(\d{3})+(?!\d))/g, ".") + "," + amount.abs().toFixed(2).slice(-2)
      paid: if(paid, "R$ " + paid.abs().floor().toString().replace(/\B(?=(\d{3})+(?!\d))/g, ".") + "," + paid.abs().toFixed(2).slice(-2), "")
    views:
      - type: table
        name: Bills
        order:
          - file.name
          - formula.amount
          - formula.paid
        summaries:
          formula.amount: Σ
          formula.paid: Σ
    """#

    @Test func totalsAmountsWrittenAsText() throws {
        let base = try BaseFile.parse(Self.reais)
        let records = [
            note("amount: 1500\npaid: 1500", name: "Rent"),
            note("amount: 234.56", name: "Power"),
            note("amount: 1234.5\npaid: 1300", name: "Groceries"),
            note("amount: -10.5", name: "Refund"),
        ]
        let table = BaseQuery(base: base, basePath: "Bills.base", records: records, resolver: LinkResolver(tree: [])).table(for: base.views[0])
        #expect(table.rows.map { $0.cells[1] } == [.string("R$ 1.234,50"), .string("R$ 234,56"), .string("-R$ 10,50"), .string("R$ 1.500,00")])
        #expect(table.rows.map { $0.cells[2] } == [.string("R$ 1.300,00"), .string(""), .string(""), .string("R$ 1.500,00")])
        #expect(table.summaries[1]?.value == .string("R$ 2.958,56"))
        #expect(table.summaries[2]?.value == .string("R$ 2.800,00"))
        let texts = table.rows.flatMap(\.cells).map(\.text) + table.summaries.compactMap { $0?.value.text }
        #expect(!texts.contains { $0.localizedCaseInsensitiveContains("nan") })
    }

    @Test func totalsANegativeBalance() throws {
        let base = try BaseFile.parse(Self.reais)
        let records = [note("amount: 100", name: "Bill"), note("amount: -1250.75", name: "Payment")]
        let table = BaseQuery(base: base, basePath: "Bills.base", records: records, resolver: LinkResolver(tree: [])).table(for: base.views[0])
        #expect(table.summaries[1]?.value == .string("-R$ 1.150,75"))
        #expect(table.summaries[2]?.value == .string("R$ 0,00"))
    }
}

/// `random()` gives each note one number per view load, which its filters, sort, group and cells all see.
@Suite struct BaseRandomTests {
    let base = try! BaseFile.parse("""
    formulas:
      r: random()
      bucket: (random() * 3).floor()
    views:
      - type: table
        name: Sorted
        filters: 'random() < 0.5'
        order: [file.name, formula.r, formula.bucket]
        sort:
          - property: formula.r
            direction: ASC
      - type: table
        name: Grouped
        groupBy:
          property: formula.bucket
          direction: ASC
        order: [file.name, formula.r]
    """)
    let notes = (1...60).map { note("", name: "Nota \($0)") }

    func numbers(_ table: BaseTable) -> [Double] {
        table.rows.map { if case .number(let number) = $0.cells[1] { number } else { -1 } }
    }

    @Test func givesEachNoteOneNumber() {
        let query = BaseQuery(base: base, basePath: "Random.base", records: notes, resolver: LinkResolver(tree: []))
        let table = query.table(for: base.views[0])
        let numbers = numbers(table)
        #expect(!numbers.isEmpty)
        #expect(numbers.allSatisfy { (0..<0.5).contains($0) })
        #expect(numbers == numbers.sorted())
        #expect(table.rows.map { $0.cells[2] } == numbers.map { .number(($0 * 3).rounded(.down)) })

        let grouped = query.table(for: base.views[1])
        for group in grouped.groups ?? [] {
            for row in group.rows {
                guard case .number(let number) = row.cells[1] else { continue }
                #expect(group.value == .number((number * 3).rounded(.down)))
            }
        }
    }

    @Test func keepsTheNumbersUntilTheViewLoadsAgain() {
        let query = BaseQuery(base: base, basePath: "Random.base", records: notes, resolver: LinkResolver(tree: []))
        let first = numbers(query.table(for: base.views[1]))
        #expect(numbers(query.table(for: base.views[1])) == first)
        query.replace(note("edited: true", name: "Nota 1"))
        #expect(numbers(query.with(base).table(for: base.views[1])) == first)
        let reloaded = BaseQuery(base: base, basePath: "Random.base", records: notes, resolver: LinkResolver(tree: []))
        reloaded.keepRandomNumbers(of: query)
        #expect(numbers(reloaded.table(for: base.views[1])) == first)
        query.drawRandomNumbers()
        #expect(numbers(query.table(for: base.views[1])) != first)
    }

    /// The first `random()` formula's preview draws the numbers, and the table shows them once it's saved.
    @Test func previewsTheNumbersTheTableShows() throws {
        let plain = try BaseFile.parse("views:\n  - type: table\n    name: Table\n    order: [file.name]\n")
        let query = BaseQuery(base: plain, basePath: "Random.base", records: notes, resolver: LinkResolver(tree: []))
        _ = query.table(for: plain.views[0])
        let paths = notes.prefix(3).map(\.item.path)
        let preview = query.preview("random()", key: "r", rows: paths)
        #expect(query.preview("random()", key: "r", rows: paths).values == preview.values)

        var saved = plain
        saved.formulas["r"] = "random()"
        saved.views[0].order.append("formula.r")
        let table = query.with(saved).table(for: saved.views[0])
        #expect(Array(table.rows.prefix(3).map { $0.cells[1] }) == preview.values)
    }
}
