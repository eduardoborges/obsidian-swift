import Foundation
import Testing
import Yams
@testable import VaultKit

/// What the table writes into its base: summaries the base defines. Each change goes in line by
/// line, so the comments have to stay.
@Suite struct BaseTableWriterTests {
    let source = """
        # Contas
        formulas:
          brl: 'valor.toFixed(2)'
        views:
          - type: table
            name: Todas # a vista principal
            order:
              - file.name
              - valor
              - formula.brl
            summaries:
              valor: Sum

        """

    // MARK: Custom summaries

    /// Modeled on a real base: a summary that adds up amounts written as text like `R$ 1.234,56`.
    let brazilianTotal = #"if((values.map(number(value.replace("R$ ", "").replace(/\./g, "").replace(",", "."))).sum()) < 0, "-", "") + "R$ " + (values.map(number(value.replace("R$ ", "").replace(/\./g, "").replace(",", "."))).sum()).abs().toFixed(2)"#

    @Test func addsASummaryAndShowsItUnderTheColumn() throws {
        let written = try BaseFileWriter.addingSummary("Σ", formula: brazilianTotal, forColumn: "formula.brl", inView: 0, of: source)
        let base = try BaseFile.parse(written)
        #expect(base.summaries["Σ"] == brazilianTotal)
        #expect(base.views[0].summaries == ["valor": "Sum", "formula.brl": "Σ"])
        #expect(written.hasPrefix("# Contas\n"))
        #expect(written.contains("name: Todas # a vista principal\n"))
        // In single quotes, as a new formula goes.
        #expect(written.contains("summaries:\n  Σ: '"))
    }

    @Test func writesTheSummaryLineByLine() throws {
        let written = try BaseFileWriter.write(source) { root throws(BaseError) in
            try FormulaChange("Σ", expression: brazilianTotal, section: "summaries", in: root)
        }
        #expect(!written.rewritten)
        #expect(try BaseFile.parse(written.text).summaries["Σ"] == brazilianTotal)
    }

    @Test func replacesTheFormulaOfASummaryOfTheSameName() throws {
        let defined = source + "summaries:\n  Total: values.sum() # soma\n"
        let written = try BaseFileWriter.addingSummary("Total", formula: "values.sum().round()", forColumn: "valor", inView: 0, of: defined)
        #expect(written.contains("summaries:\n  Total: values.sum().round() # soma\n"))
        #expect(try BaseFile.parse(written).views[0].summaries["valor"] == "Total")
    }

    @Test func refusesASummaryWithoutAName() {
        #expect(throws: BaseError.self) {
            try BaseFileWriter.addingSummary("  ", formula: "values.length", forColumn: "valor", inView: 0, of: source)
        }
    }
}

@Suite struct BaseSummaryPreviewTests {
    @Test func previewsASummaryOverTheColumnsValues() throws {
        let base = try BaseFile.parse("views:\n  - type: table\n    name: T\n")
        let query = BaseQuery(base: base, basePath: "T.base", records: [], resolver: LinkResolver(tree: try VaultScanner.scan(sampleVault)))
        let values: [BaseValue] = [.number(2), .number(3), .null]
        #expect(query.summaryPreview("values.filter(value).length", of: values).values == [.number(2)])
        #expect(query.summaryPreview("", of: values).values == [.null])
        let broken = query.summaryPreview("values.sum(", of: values)
        #expect(broken.problem != nil)
        #expect(broken.values.isEmpty)
    }
}
