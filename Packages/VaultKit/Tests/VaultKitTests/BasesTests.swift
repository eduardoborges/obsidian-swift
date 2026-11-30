import Foundation
import Testing
@testable import VaultKit

@Suite struct BaseExpressionTests {
    func evaluate(_ source: String) -> BaseValue {
        let query = BaseQuery(base: try! BaseFile.parse(""), basePath: "", records: [], resolver: LinkResolver(tree: []))
        return RowEvaluation(query: query, record: nil).evaluate(source)
    }

    @Test func followsOperatorPrecedence() {
        #expect(evaluate("1 + 2 * 3") == .number(7))
        #expect(evaluate("(1 + 2) * 3") == .number(9))
        #expect(evaluate("10 % 4 == 2 && !false") == .bool(true))
        #expect(evaluate("-3 + 1") == .number(-2))
    }

    @Test func addsStringsLikeJavaScript() {
        #expect(evaluate(#""a" + 1"#) == .string("a1"))
        #expect(evaluate(#"'nota ' + 4.5"#) == .string("nota 4.5"))
    }

    @Test func evaluatesOnlyTheBranchIfTakes() {
        #expect(evaluate("if(false, 1)") == .null)
        #expect(evaluate("if(1 > 0, 'sim', nope())") == .string("sim"))
    }

    @Test func callsMethods() {
        #expect(evaluate("(10 / 3).round(1)") == .number(3.3))
        #expect(evaluate(#""★".repeat(3)"#) == .string("★★★"))
        #expect(evaluate("'Duna'.lower().startsWith('du')") == .bool(true))
        #expect(evaluate("3.14159.toFixed(2)") == .string("3.14"))
        #expect(evaluate("'a,b,c'.split(',').length") == .number(3))
    }

    @Test func runsListCallbacks() {
        #expect(evaluate("[1, 2, 3].map(value * 2)") == .list([.number(2), .number(4), .number(6)]))
        #expect(evaluate("[1, 2, 3, 4].filter(value % 2 == 0)") == .list([.number(2), .number(4)]))
        #expect(evaluate("[1, 2, 3].reduce(acc + value, 0)") == .number(6))
        #expect(evaluate("[3, 1, 2].sort().join('-')") == .string("1-2-3"))
    }

    @Test(arguments: testZones) func doesDateMath(zone: String) {
        inZone(zone) {
            #expect(evaluate(#"(date("2026-11-01") + "1M").format("YYYY-MM-DD")"#) == .string("2026-12-01"))
            #expect(evaluate(#"(date("2026-11-10") - date("2026-11-01")).toString()"#) == .string("9 days"))
            #expect(evaluate(#"date("2026-11-01") < date("2026-11-02")"#) == .bool(true))
            #expect(evaluate(#"date("2026-11-01").month"#) == .number(11))
        }
    }

    @Test func survivesInfinityAndNaN() {
        #expect(evaluate(#""█".repeat(1 / 0)"#) == .error("repeat() needs a count from 0 to 10000"))
        #expect(evaluate("[1, 2][1 / 0]") == .null)
        // JavaScript gives NaN for 0 / 0, which a cell would print as "NaN".
        #expect(evaluate("[1, 2, 3].slice(0 / 0)") == .error("Can't use / on 0 and 0"))
        #expect(evaluate("(1 / 0).toString()") == .string("Infinity"))
        #expect(evaluate("1.5.toFixed(1 / 0)") == .string("2"))
    }

    /// As in Obsidian, arithmetic with a missing value gives nothing, except that `+` with text joins it as "".
    @Test func leavesArithmeticWithAMissingValueEmpty() {
        #expect(evaluate("missing + 1") == .null)
        #expect(evaluate("1 / missing") == .null)
        #expect(evaluate("0 / missing") == .null)
        #expect(evaluate("-missing") == .null)
        #expect(evaluate("[1] + missing") == .null)
        #expect(evaluate(#"duration("1d") * missing"#) == .null)
        #expect(evaluate("now() - missing") == .null)
        #expect(evaluate(#""a" + missing"#) == .string("a"))
    }

    @Test func turnsMistakesIntoErrorValues() {
        guard case .error = evaluate("nope()") else { Issue.record("expected an error"); return }
        guard case .error = evaluate("1 +") else { Issue.record("expected a syntax error"); return }
        guard case .error = evaluate("'a' - 1") else { Issue.record("expected a type error"); return }
    }
}

@Suite struct BaseQueryTests {
    let tree = try! VaultScanner.scan(sampleVault)

    func query() throws -> (BaseFile, BaseQuery) {
        let text = try String(contentsOf: sampleVault.appending(path: "Leituras.base"), encoding: .utf8)
        let base = try BaseFile.parse(text)
        let records = tree.allFiles.map(BaseRecord.load)
        return (base, BaseQuery(base: base, basePath: "Leituras.base", records: records, resolver: LinkResolver(tree: tree)))
    }

    @Test func listsBaseFilesInTheTree() {
        #expect(tree.item(atPath: "Leituras.base")?.kind == .base)
    }

    @Test func parsesTheFixture() throws {
        let (base, _) = try query()
        #expect(base.views.map(\.name) == ["Todos", "Na fila"])
        #expect(base.views[0].order.first == "file.name")
        #expect(base.views[0].summaries["paginas"] == "Sum")
        #expect(base.title(for: "paginas") == "Páginas")
        #expect(base.title(for: "file.name") == "Name")
        #expect(base.filters == .and([.expression(#"file.inFolder("Leituras")"#), .expression(#"tipo == "livro""#)]))
    }

    @Test func namesFilePropertiesAsObsidianDoes() throws {
        let base = try BaseFile.parse("properties:\n  file.mtime:\n    displayName: Changed\n")
        #expect(base.title(for: "file.ctime") == "created time")
        #expect(base.title(for: "file.ext") == "file extension")
        #expect(base.title(for: "file.folder") == "folder")
        #expect(base.title(for: "file.backlinks") == "file backlinks")
        #expect(base.title(for: "file.mtime") == "Changed")
        // A field Obsidian has no label for keeps its name.
        #expect(base.title(for: "file.properties") == "properties")
    }

    @Test func buildsTheTableWithTotals() throws {
        let (base, query) = try query()
        let table = query.table(for: base.views[0])
        // "Lista de desejos" sits in the folder but isn't a book.
        #expect(table.rows.map(\.item.name) == ["Clean Code", "Duna", "Neuromancer", "O Hobbit", "Sapiens"])
        #expect(table.columns.map(\.title) == ["Name", "Autor", "Páginas", "Nota", "Estrelas", "Lido", "Início", "Restantes"])

        let duna = table.rows[1].cells
        #expect(duna[0] == .string("Duna.md"))
        #expect(duna[4] == .string("★★★★★"))
        #expect(duna[7] == .number(0))
        #expect(table.rows[0].cells[4] == .string(""))

        let totals = table.summaries.map { $0?.value }
        #expect(totals[2] == .number(2156))
        #expect(totals[3] == .number(4))
        #expect(totals[5] == .number(3))
        #expect(totals[6]?.text == "2026-08-15")
        #expect(totals[7] == .number(895))
        #expect(totals[0] == nil)
    }

    @Test func appliesViewFilters() throws {
        let (base, query) = try query()
        let table = query.table(for: base.views[1])
        #expect(table.rows.map(\.item.name) == ["Clean Code", "Sapiens"])
        #expect(table.summaries[2]?.value == .number(447.5))
    }

    @Test func answersFileQuestions() throws {
        let (_, query) = try query()
        let duna = try #require(query.records.first { $0.item.name == "Duna" })
        let row = RowEvaluation(query: query, record: duna)
        #expect(row.evaluate(#"file.hasTag("ficcao")"#) == .bool(true))
        #expect(row.evaluate(#"file.hasLink("Ideias soltas")"#) == .bool(true))
        #expect(row.evaluate(#"file.inFolder("Leit")"#) == .bool(false))
        #expect(row.evaluate("file.folder") == .string("Leituras"))
        #expect(row.evaluate("note.paginas > 500") == .bool(true))
        // Obsidian names the vault's own folder `/`.
        let welcome = try #require(query.records.first { $0.item.path == "Bem-vindo.md" })
        #expect(RowEvaluation(query: query, record: welcome).evaluate("file.folder") == .string("/"))
    }

    /// `link.linksTo(file)` is true when the linked note links to `file`. The link pointing at `file` doesn't count.
    @Test func checksTheLinksOfALinkedNote() throws {
        let (_, query) = try query()
        let row = RowEvaluation(query: query, record: try #require(query.records.first { $0.item.name == "Sapiens" }))
        #expect(row.evaluate(#"link("Duna").linksTo(file("Ideias soltas.md"))"#) == .bool(true))
        #expect(row.evaluate(#"link("Ideias soltas").linksTo(file("Ideias soltas.md"))"#) == .bool(false))
        #expect(row.evaluate(#"link("Duna").linksTo(file("Bem-vindo.md"))"#) == .bool(false))
        #expect(row.evaluate(#"link("Nota que não existe").linksTo(file("Ideias soltas.md"))"#) == .bool(false))
    }

    @Test func readsColumnKeysAsNamesNotFormulas() throws {
        let base = try BaseFile.parse("views:\n  - type: table\n    name: T\n    order: [file.name, due-date]\n")
        let note = try #require(tree.item(atPath: "Bem-vindo.md"))
        var record = BaseRecord.load(note)
        record = BaseRecord(item: record.item, properties: ["due-date": .string("amanhã")], tags: [], links: [], size: 0, created: nil, modified: nil)
        let query = BaseQuery(base: base, basePath: "", records: [record], resolver: LinkResolver(tree: tree))
        #expect(query.table(for: base.views[0]).rows.first?.cells == [.string("Bem-vindo.md"), .string("amanhã")])
    }

    @Test func reportsFiltersItCantRun() throws {
        let base = try BaseFile.parse("filters:\n  nor: [a]\nviews:\n  - type: table\n    name: T\n    filters: 'nope()'\n")
        #expect(base.problems.count == 1)
        let (_, fixture) = try query()
        let table = BaseQuery(base: base, basePath: "", records: fixture.records, resolver: fixture.resolver).table(for: base.views[0])
        #expect(table.rows.isEmpty)
        #expect(table.problems == ["Filter nope(): Unknown function nope()"])
    }

    @Test func catchesFormulasThatUseThemselves() throws {
        let base = try BaseFile.parse("formulas:\n  a: 'formula.b + 1'\n  b: 'formula.a + 1'\n")
        let query = BaseQuery(base: base, basePath: "", records: [], resolver: LinkResolver(tree: []))
        guard case .error = RowEvaluation(query: query, record: nil).evaluate("formula.a") else {
            Issue.record("expected an error")
            return
        }
    }
}
