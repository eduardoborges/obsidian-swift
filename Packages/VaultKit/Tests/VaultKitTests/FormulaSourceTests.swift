import Foundation
import Testing
@testable import VaultKit

@Suite struct FormulaSourceTests {
    private func source(of formula: String, with others: [String: String] = [:]) throws -> String? {
        var base = try BaseFile.parse("formulas: {}\n")
        base.formulas = others.merging(["shown": formula]) { _, new in new }
        return base.sourceProperty(ofFormula: "shown")
    }

    @Test(arguments: [
        (#""R$ " + valor.toFixed(2)"#, "valor"),
        (#"if(valor < 0, "-", "") + "R$ " + valor.abs().floor().toString().replace(/\B(?=(\d{3})+(?!\d))/g, ".") + "," + valor.abs().toFixed(2).slice(-2)"#, "valor"),
        (#"data.format("YYYY-MM")"#, "data"),
        (#"if(aliquota_iss, aliquota_iss.toFixed(2).replace(".", ",") + "%", "")"#, "aliquota_iss"),
        (##"html("<span style='background:" + if(status == "pago", "#2e7d32", "#cc092f") + "'>" + status + "</span>")"##, "status"),
        (#"note.valor * 2"#, "valor"),
        (#"note["due-date"].format("DD/MM")"#, "due-date"),
        (#"file.name + " " + valor"#, "valor"),
        (#"if(valor > this.limite, "alto", "baixo")"#, "valor"),
        (#"tags.map(value + "!")"#, "tags"),
        (#"paginas.reduce(acc + value, 0)"#, "paginas"),
    ])
    func findsTheOnePropertyAFormulaShows(formula: String, property: String) throws {
        #expect(try source(of: formula) == property)
    }

    @Test(arguments: [
        // Two properties: which one the cell stands for can't be told.
        #"(valor_pago - valor).abs()"#,
        #"if(lido, 0, paginas)"#,
        #"lista.filter(value > limite)"#,
        // None.
        #"file.name.upper()"#,
        #"today().format("YYYY")"#,
        // A name worked out when the formula runs.
        #"note[campo]"#,
        #"note"#,
        // Doesn't parse.
        #"valor +"#,
    ])
    func findsNothingWhenThePropertyIsUnclear(formula: String) throws {
        #expect(try source(of: formula) == nil)
    }

    @Test func followsTheFormulasItReads() throws {
        #expect(try source(of: "formula.dobro + 1", with: ["dobro": "valor * 2"]) == "valor")
        #expect(try source(of: #"formula["dobro"] + 1"#, with: ["dobro": "valor * 2"]) == "valor")
        #expect(try source(of: "formula.dobro + outro", with: ["dobro": "valor * 2"]) == nil)
        #expect(try source(of: "formula.sumiu + valor") == nil)
        #expect(try source(of: "formula.a + valor", with: ["a": "formula.b", "b": "formula.a"]) == "valor")
    }
}
