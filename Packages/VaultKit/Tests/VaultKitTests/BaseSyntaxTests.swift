import Foundation
import Testing
@testable import VaultKit

/// Object literals and bracket access, from Obsidian's syntax page.
@Suite struct BaseSyntaxTests {
    @Test func readsObjectLiterals() {
        #expect(evaluate("{'nome': 'Duna', paginas: 412}") == .object(["nome": .string("Duna"), "paginas": .number(412)]))
        #expect(evaluate(#"{"a": 1, 'b': [1, 2]}.b[1]"#) == .number(2))
        #expect(evaluate("{'b': 1, 'a': 2}.keys()") == .list([.string("a"), .string("b")]))
        #expect(evaluate("{}") == .object([:]))
        #expect(evaluate("{}.isEmpty()") == .bool(true))
        #expect(evaluate("{'a': 1, 'a': 2}.a") == .number(2))
        #expect(evaluate("{'r': /a/}.r.matches('ba')") == .bool(true))
        #expect(evaluate("{'a': {'b': 'c'}}['a']['b']") == .string("c"))
    }

    @Test func rejectsBrokenObjects() {
        for source in ["{a}", "{'a': 1", "{'a' 1}", "{1: 2}", "{'a': 1,}"] {
            guard case .error = evaluate(source) else {
                Issue.record("\(source) should be a syntax error")
                continue
            }
        }
    }

    let vault = SyntheticVault([
        "Casa.md": "---\nprice: 12\ndue-date: 2026-12-01\nType icon: 🏠\n---\n",
    ])
    static let base = """
        formulas:
          Type icon: "'🏠 ' + note['Type icon']"
          dobro: "formula['Type icon'] + formula['Type icon']"
          eu: "formula['eu']"
        """

    @Test func readsPropertiesFormulasAndFileFieldsWithBrackets() {
        #expect(vault.evaluate("note['price'] * 2", at: "Casa.md") == .number(24))
        #expect(vault.evaluate(#"note["due-date"].day"#, at: "Casa.md", base: Self.base) == .number(1))
        #expect(vault.evaluate("formula['Type icon']", at: "Casa.md", base: Self.base) == .string("🏠 🏠"))
        #expect(vault.evaluate("formula.dobro", at: "Casa.md", base: Self.base) == .string("🏠 🏠🏠 🏠"))
        #expect(vault.evaluate("file['name']", at: "Casa.md") == .string("Casa.md"))
        #expect(vault.evaluate("this['file'].name", at: "Casa.md") == .string("Base.base"))
        #expect(vault.evaluate("formula['eu']", at: "Casa.md", base: Self.base) == .error("Formula eu uses itself"))
    }

    /// Delete Formula lists the formulas that still use the deleted one, written either way.
    @Test func findsFormulasThatUseOneThroughBrackets() throws {
        let base = try BaseFile.parse(Self.base)
        #expect(base.formulas(using: "Type icon") == ["dobro"])
    }
}
