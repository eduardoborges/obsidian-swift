import Foundation
import Testing
import Yams
@testable import VaultKit

/// What the table writes into its base: column widths and summaries the base defines. Each change goes in line by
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

    // MARK: Column widths

    @Test func readsColumnSizeAsObsidianWritesIt() throws {
        let base = try BaseFile.parse("""
            views:
              - type: table
                name: T
                columnSize:
                  file.name: 505
                  note.area: 139.6
                  formula.brl: 0
                  topic: wide
                  valor: 300
            """)
        // `note.` goes, as in `order`; a width that isn't a number above zero doesn't count, and Obsidian doesn't
        // read a bare key like `valor`.
        #expect(base.views[0].columnSize == ["file.name": 505, "area": 140])
    }

    @Test func drawsNoColumnNarrowerThanObsidiansMinimum() throws {
        let base = try BaseFile.parse("""
            views:
              - type: table
                name: T
                columnSize:
                  note.feito: 24
                  note.area: 60
            """)
        #expect(base.views[0].columnWidth(of: "feito") == 40)
        #expect(base.views[0].columnWidth(of: "area") == 60)
        #expect(base.views[0].columnWidth(of: "file.name") == nil)
    }

    @Test func writesANewWidthUnderTheViewWithNoteInItsKey() throws {
        let written = try BaseFileWriter.settingColumnWidth(212, forColumn: "valor", inView: 0, of: source)
        #expect(written == source.replacingOccurrences(of: "      valor: Sum\n", with: "      valor: Sum\n    columnSize:\n      note.valor: 212\n"))
        #expect(try BaseFile.parse(written).views[0].columnSize == ["valor": 212])

        let both = try BaseFileWriter.settingColumnWidth(300, forColumn: "file.name", inView: 0, of: written)
        #expect(both.hasSuffix("    columnSize:\n      note.valor: 212\n      file.name: 300\n"))
        #expect(both.hasPrefix("# Contas\n"))
        #expect(both.contains("name: Todas # a vista principal\n"))
    }

    @Test func writesTheKeyObsidianReadsBesideABareOne() throws {
        let bare = source + "    columnSize:\n      valor: 120 # estreita\n"
        let written = try BaseFileWriter.settingColumnWidth(180, forColumn: "valor", inView: 0, of: bare)
        #expect(written == bare + "      note.valor: 180\n")
        #expect(try BaseFile.parse(written).views[0].columnSize == ["valor": 180])
        #expect(try BaseFileWriter.settingColumnWidth(nil, forColumn: "valor", inView: 0, of: written) == bare)
        #expect(try BaseFileWriter.settingColumnWidth(nil, forColumn: "valor", inView: 0, of: bare) == bare)
    }

    @Test func resetsAWidth() throws {
        let two = source + "    columnSize:\n      note.valor: 120\n      file.name: 300\n"
        let one = try BaseFileWriter.settingColumnWidth(nil, forColumn: "valor", inView: 0, of: two)
        #expect(one == source + "    columnSize:\n      file.name: 300\n")
        // The last width takes the key along.
        #expect(try BaseFileWriter.settingColumnWidth(nil, forColumn: "file.name", inView: 0, of: one) == source)
        // A column without a width leaves the file alone.
        #expect(try BaseFileWriter.settingColumnWidth(nil, forColumn: "formula.brl", inView: 0, of: one) == one)
    }

    @Test func writesWidthsLineByLine() throws {
        let written = try BaseFileWriter.write(source) { root throws(BaseError) in
            SetChange(["views", 0, "columnSize", "note.valor"], to: .integer(150), in: root)
        }
        #expect(!written.rewritten)
    }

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
