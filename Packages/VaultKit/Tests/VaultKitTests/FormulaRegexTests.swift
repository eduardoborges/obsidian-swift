import Foundation
import Testing
@testable import VaultKit

/// Regex literals, `html()` and `sum()`, which bases made in Obsidian use.
@Suite struct FormulaRegexTests {
    func evaluate(_ source: String, locals: [String: BaseValue] = [:]) -> BaseValue {
        let query = BaseQuery(base: try! BaseFile.parse(""), basePath: "", records: [], resolver: LinkResolver(tree: []))
        return RowEvaluation(query: query, record: nil).evaluate(source, locals: locals)
    }

    @Test func tellsRegexFromDivision() {
        #expect(evaluate("12 / 4 / 3") == .number(1))
        #expect(evaluate("(9) / 3") == .number(3))
        #expect(evaluate(#""a.b.c".replace(/\./g, "")"#) == .string("abc"))
        #expect(evaluate(#""a.b.c".replace(/\./, "")"#) == .string("ab.c"))
        #expect(evaluate(#""b.a.b".replace(/(?<=a)\./, "")"#) == .string("b.ab"))
        #expect(evaluate(#""1234567".replace(/\B(?=(\d{3})+(?!\d))/, ".")"#) == .string("1.234567"))
        #expect(evaluate(#""a/b".replace(/[/]/, "-")"#) == .string("a-b"))
        #expect(evaluate(#""Aa".replaceAll(/a/i, "x")"#) == .string("xx"))
        #expect(evaluate(#""a1b22c".split(/\d+/)"#) == .list([.string("a"), .string("b"), .string("c")]))
        #expect(evaluate(#"/^\d+$/.matches("2026")"#) == .bool(true))
        #expect(evaluate(#""ab".replace(/(a)(b)/, "$2$1 $& $$")"#) == .string("ba ab $"))
        #expect(evaluate(#""x".replace(/(/, "")"#) == .error("Invalid regular expression /(/"))
        // Inside [...] a slash doesn't close the regex, so this one never ends.
        #expect(evaluate(#""x".replace(/[/, "")"#) == .error(#"Unclosed regular expression in "x".replace(/[/, "")"#))
    }

    /// The Brazilian money format a real base builds with a lookahead regex, and its total.
    @Test func formatsMoneyAndSumsIt() {
        let brl = #"if(valor < 0, "-", "") + "R$ " + valor.abs().floor().toString().replace(/\B(?=(\d{3})+(?!\d))/g, ".") + "," + valor.abs().toFixed(2).slice(-2)"#
        #expect(evaluate(brl, locals: ["valor": .number(1234567.5)]) == .string("R$ 1.234.567,50"))
        #expect(evaluate(brl, locals: ["valor": .number(-836)]) == .string("-R$ 836,00"))

        let total = #"values.map(number(value.replace("R$ ", "").replace(/\./g, "").replace(",", "."))).sum()"#
        #expect(evaluate(total, locals: ["values": .list([.string("R$ 1.154,95"), .string("R$ 836,00")])]) == .number(1990.95))
    }

    @Test func turnsStyledSpansIntoLabels() {
        let html = evaluate(#"html("<span style='background:#2e7d32;color:#fff;padding:2px 10px'>" + "pago" + "</span>")"#)
        guard case .html(let source) = html else {
            Issue.record("html() gave \(html)")
            return
        }
        #expect(HTMLLabel(source) == HTMLLabel("<span style='background:#2e7d32;color:#fff'>pago</span>"))
        #expect(HTMLLabel(source).markup.runs == [HTMLMarkup.Run(text: "pago")])
        #expect(HTMLLabel(source).text == "pago")
        #expect(HTMLLabel(source).background == "#2e7d32")
        #expect(HTMLLabel(source).foreground == "#fff")
        #expect(html.text == "pago")

        #expect(HTMLLabel("<b>Tom &amp; Jerry</b>").text == HTMLLabel("Tom & Jerry").text)
        #expect(HTMLLabel("<b>Tom &amp; Jerry</b>").background == nil)
        #expect(HTMLLabel.rgb("#fff")! == (1, 1, 1))
        #expect(HTMLLabel.rgb("red") == nil)
    }
}
