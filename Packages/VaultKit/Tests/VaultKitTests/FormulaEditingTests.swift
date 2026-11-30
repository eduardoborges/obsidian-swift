import Foundation
import Testing
@testable import VaultKit

@Suite struct FormulaKeyTests {
    let source = try! String(contentsOf: sampleVault.appending(path: "Leituras.base"), encoding: .utf8)

    @Test(arguments: [
        ("valor", "valor"),
        ("True", "true"),
        ("2026 total", "f_2026_total"),
        ("Preço médio", "preco_medio"),
        ("🏠 Casa", "casa"),
        ("🏠", "formula"),
        ("", "formula"),
        ("日本", "ri_ben"),
        ("  Valor -- pago!  ", "valor_pago"),
        ("Straße", "strasse"),
    ])
    func spellsTheNameAsAKey(name: String, key: String) throws {
        #expect(try BaseFile.parse(source).newFormulaKey(for: name) == key)
    }

    @Test func numbersAKeyTheBaseHas() throws {
        let base = try BaseFile.parse("formulas:\n  valor: '1'\n  Valor_2: '2'\n")
        #expect(base.newFormulaKey(for: "Valor") == "valor_3")
        #expect(base.newFormulaKey(for: "Outro") == "outro")
    }

    @Test func keepsLongKeysShort() throws {
        let key = try BaseFile.parse("").newFormulaKey(for: "Valor total pago em dois mil e vinte e seis com juros")
        #expect(key == "valor_total_pago_em_dois_mil_e")
        #expect(key.count <= 32)
    }

    /// The key goes through the writer and back, and `formula.<key>` reads as that formula both as a
    /// column and inside another expression.
    @Test(arguments: ["True", "2026 total", "Preço médio", "🏠 Casa", "🏠"])
    func worksInTheBaseAndInExpressions(name: String) throws {
        let key = try BaseFile.parse(source).newFormulaKey(for: name)
        var text = try BaseFileWriter.settingFormula(key, to: "paginas * 2", in: source)
        text = try BaseFileWriter.addingColumn("formula." + key, toView: 0, of: text)
        text = try BaseFileWriter.settingDisplayName(name, forColumn: "formula." + key, in: text)
        let base = try BaseFile.parse(text)
        #expect(base.formulas[key] == "paginas * 2")
        #expect(base.title(for: "formula." + key) == name)

        let tree = try VaultScanner.scan(sampleVault)
        let query = BaseQuery(base: base, basePath: "Leituras.base", records: tree.allFiles.map(BaseRecord.load), resolver: LinkResolver(tree: tree))
        let table = query.table(for: base.views[0])
        let duna = try #require(table.rows.first { $0.item.name == "Duna" })
        #expect(table.columns.last?.key == "formula." + key)
        #expect(duna.cells.last == .number(1360))

        let record = try #require(query.records.first { $0.item.name == "Duna" })
        #expect(RowEvaluation(query: query, record: record).evaluate("formula.\(key) + 1") == .number(1361))
    }
}

@Suite struct FormulaPreviewTests {
    let tree = try! VaultScanner.scan(sampleVault)

    func query() throws -> (BaseFile, BaseQuery) {
        let text = try String(contentsOf: sampleVault.appending(path: "Leituras.base"), encoding: .utf8)
        let base = try BaseFile.parse(text)
        return (base, BaseQuery(base: base, basePath: "Leituras.base", records: tree.allFiles.map(BaseRecord.load), resolver: LinkResolver(tree: tree)))
    }

    let rows = ["Leituras/Duna.md", "Leituras/Sapiens.md", "Bem-vindo.md", "Not/There.md"]

    @Test func givesTheValueForEachRow() throws {
        let (_, query) = try query()
        let preview = query.preview("paginas * 2", key: "dobro", rows: rows)
        #expect(preview.problem == nil)
        #expect(preview.values == [.number(1360), .number(928), .number(0), .null])
    }

    @Test func usesTheOtherFormulas() throws {
        let (_, query) = try query()
        let preview = query.preview("formula.restantes + 1", key: "nova", rows: Array(rows.prefix(2)))
        #expect(preview.values == [.number(1), .number(465)])
    }

    @Test func replacesTheFormulaBeingEdited() throws {
        let (base, query) = try query()
        let preview = query.preview("'sem estrelas'", key: "estrelas", rows: ["Leituras/Duna.md"])
        #expect(preview.values == [.string("sem estrelas")])
        // The query itself still has the saved formula.
        let table = query.table(for: base.views[0])
        #expect(table.rows[1].cells[4] == .string("★★★★★"))
    }

    @Test func reportsAFormulaThatUsesItself() throws {
        let (_, query) = try query()
        let preview = query.preview("formula.nova + 1", key: "nova", rows: ["Leituras/Duna.md"])
        #expect(preview.problem == nil)
        #expect(preview.values == [.error("Formula nova uses itself")])
    }

    @Test func saysWhyItDoesNotParse() throws {
        let (_, query) = try query()
        #expect(query.preview("if(lido, 'sim", key: "nova", rows: rows) == FormulaPreview(problem: "Unclosed string", values: []))
        #expect(query.preview("paginas *", key: "nova", rows: rows).problem == "Unexpected end of formula")
        #expect(query.preview("if(lido, 1", key: "nova", rows: rows).problem == "Expected ',' or ')'")
    }

    @Test func givesNothingForAnEmptyExpression() throws {
        let (_, query) = try query()
        #expect(query.preview("  \n", key: "nova", rows: rows) == FormulaPreview(problem: nil, values: []))
    }

    @Test func listsThePropertiesOfTheRows() throws {
        let (_, query) = try query()
        #expect(query.propertyKeys(of: ["Leituras/Duna.md", "Not/There.md"]) == ["autor", "inicio", "lido", "nota", "paginas", "tags", "tipo"])
    }
}

@Suite struct FormulaPreviewPerformanceTests {
    /// The preview runs on every keystroke in the editor, over a base's whole set of notes.
    @Test func previewOverManyNotes() throws {
        let records = (0..<2000).map { index in
            BaseRecord(
                item: VaultItem(url: URL(filePath: "/tmp/Nota \(index).md"), path: "Nota \(index).md", kind: .note, children: nil),
                properties: ["paginas": .number(Double(index))], tags: [], links: [], size: 0, created: nil, modified: nil
            )
        }
        let base = try BaseFile.parse("formulas:\n  dobro: 'paginas * 2'\n")
        let query = BaseQuery(base: base, basePath: "", records: records, resolver: LinkResolver(tree: []))
        let paths = records.prefix(5).map(\.item.path)
        var preview: FormulaPreview?
        let time = ContinuousClock().measure {
            for _ in 0..<100 { preview = query.preview("formula.dobro + paginas", key: "nova", rows: paths) }
        }
        #expect(preview?.values.last == .number(12))
        print("perf: 2000 notes, formula preview of 5 rows \(time / 100)")
    }
}
