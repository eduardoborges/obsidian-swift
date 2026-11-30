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
