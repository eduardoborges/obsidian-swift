import Foundation
import Testing
import Yams
@testable import VaultKit

/// Writes a change with the line editor, and records an issue when the file had to be written again from
/// its tree, which would lose its comments.
func edited<Change: BaseChange>(
    _ original: String, sourceLocation: SourceLocation = #_sourceLocation,
    _ change: (Node.Mapping) throws(BaseError) -> Change
) throws -> String {
    let written = try BaseFileWriter.write(original, change)
    #expect(!written.rewritten, "The base was written again from its tree", sourceLocation: sourceLocation)
    return written.text
}

func summary(_ name: String?, _ column: String, view: Int = 0, in base: String, sourceLocation: SourceLocation = #_sourceLocation) throws -> String {
    try edited(base, sourceLocation: sourceLocation) { root throws(BaseError) in try SummaryChange(name, column: column, view: view, in: root) }
}

@Suite struct BaseFileWriterTests {
    let source = try! String(contentsOf: sampleVault.appending(path: "Leituras.base"), encoding: .utf8)

    @Test func keepsTheFileAsItWas() throws {
        // Setting a summary to what it already is gives back the same bytes, so the rewrite changes nothing else.
        #expect(try BaseFileWriter.settingSummary("Sum", forColumn: "paginas", inView: 0, of: source) == source)
    }

    @Test func changesOnlyThatSummary() throws {
        let changed = try BaseFileWriter.settingSummary("Average", forColumn: "paginas", inView: 0, of: source)
        #expect(changed == source.replacingOccurrences(of: "      paginas: Sum\n", with: "      paginas: Average\n"))

        let removed = try BaseFileWriter.settingSummary(nil, forColumn: "paginas", inView: 1, of: source)
        #expect(removed == source.replacingOccurrences(of: "    summaries:\n      paginas: Average\n", with: ""))

        let added = try BaseFileWriter.settingSummary("Filled", forColumn: "autor", inView: 1, of: source)
        #expect(added == source.replacingOccurrences(of: "      paginas: Average\n", with: "      paginas: Average\n      autor: Filled\n"))
    }

    /// Vault folders often start with an emoji, and the rewrite keeps them as they were written.
    @Test func keepsEmojiAsTheyAre() throws {
        let source = """
            filters:
              and:
                - file.inFolder("🏠 Pessoal/💰 Financas/🧾 Guias")
            formulas:
              rotulo: '"👨‍👩‍👧 " + nome'
            views:
              - type: table
                name: 📊 Todas
                order:
                  - 📅 data
                  - valor

            """
        let added = try BaseFileWriter.settingSummary("Sum", forColumn: "valor", inView: 0, of: source)
        #expect(added == source + "    summaries:\n      valor: Sum\n")
        let emojiKey = try BaseFileWriter.settingSummary("Filled", forColumn: "📅 data", inView: 0, of: source)
        #expect(emojiKey == source + "    summaries:\n      📅 data: Filled\n")
    }

    /// For files laid out in other ways, the rewrite has to mean the same base with only that summary changed.
    @Test(arguments: [
        "filters:\nviews:\n  - type: table\n    name: T\n    order: [file.name, note.autor]\n",
        "formulas:\n  rotulo: \"\\\"aspas\\\" e : dois pontos\"\nviews:\n- type: table\n  name: \"Visão\"\n  order:\n  - note.autor\n",
        "# Leituras da casa\nfilters: 'tipo == \"livro\"' # só livros\nviews:\n  - type: table\n    name: T\n    order:\n      - autor\n",
        "views:\r\n  - type: table\r\n    name: T\r\n    order:\r\n      - autor\r\n    summaries:\r\n      paginas: Sum\r\n",
    ])
    func keepsTheMeaningOfOtherLayouts(_ base: String) throws {
        let after = try BaseFileWriter.settingSummary("Unique", forColumn: "autor", inView: 0, of: base)
        var expected = try BaseFile.parse(base)
        expected.views[0].summaries["autor"] = "Unique"
        #expect(try BaseFile.parse(after) == expected)
        #expect(after.contains("\r\n") == base.contains("\r\n"))
        #expect(try summary("Unique", "autor", in: base) == after)
    }

    @Test func namesANewSummaryLikeTheViewsOrder() throws {
        let base = "views:\n  - type: table\n    name: T\n    order:\n      - note.autor\n"
        #expect(try BaseFileWriter.settingSummary("Filled", forColumn: "autor", inView: 0, of: base)
            == "views:\n  - type: table\n    name: T\n    order:\n      - note.autor\n    summaries:\n      note.autor: Filled\n")
    }

    @Test func findsColumnsWrittenWithTheirPrefix() throws {
        let base = "views:\n  - type: table\n    name: T\n    summaries:\n      note.paginas: Sum\n"
        #expect(try BaseFileWriter.settingSummary("Max", forColumn: "paginas", inView: 0, of: base)
            == "views:\n  - type: table\n    name: T\n    summaries:\n      note.paginas: Max\n")
    }

    @Test func refusesAViewThatIsntThere() {
        #expect(throws: BaseError.self) { try BaseFileWriter.settingSummary("Sum", forColumn: "paginas", inView: 5, of: source) }
    }
}

/// Summary changes made line by line, so everything around them stays as written.
@Suite struct BaseSummaryLineTests {
    let commented = """
        # Leituras da casa

        filters: 'tipo == "livro"' # só livros

        views:
          # A principal
          - type: table
            name: Todos # nome
            order:
              - autor   # quem escreveu
              - paginas

            summaries:
              paginas: Sum # total
              # mais um

          - type: table
            name: Outra

        """

    @Test func keepsCommentsAndBlankLines() throws {
        #expect(try summary("Average", "paginas", in: commented)
            == commented.replacingOccurrences(of: "paginas: Sum # total", with: "paginas: Average # total"))
        #expect(try summary("Filled", "autor", in: commented)
            == commented.replacingOccurrences(of: "paginas: Sum # total\n", with: "paginas: Sum # total\n      autor: Filled\n"))
        #expect(try summary(nil, "paginas", in: commented)
            == commented.replacingOccurrences(of: "    summaries:\n      paginas: Sum # total\n", with: ""))
        #expect(try summary("Sum", "paginas", view: 1, in: commented)
            == commented.replacingOccurrences(of: "name: Outra\n", with: "name: Outra\n    summaries:\n      paginas: Sum\n"))
    }

    @Test func keepsCRLF() throws {
        let base = commented.replacingOccurrences(of: "\n", with: "\r\n")
        #expect(try summary("Filled", "autor", in: base)
            == base.replacingOccurrences(of: "paginas: Sum # total\r\n", with: "paginas: Sum # total\r\n      autor: Filled\r\n"))
        #expect(try summary(nil, "paginas", in: base)
            == base.replacingOccurrences(of: "    summaries:\r\n      paginas: Sum # total\r\n", with: ""))
    }

    @Test func keepsAMissingFinalLineBreak() throws {
        let base = "views:\n  - type: table\n    name: T\n    order:\n      - autor"
        #expect(try summary("Unique", "autor", in: base) == base + "\n    summaries:\n      autor: Unique")
        let summarized = base + "\n    summaries:\n      autor: Unique"
        #expect(try summary(nil, "autor", in: summarized) == base)
    }

    @Test func keepsQuotesAsWritten() throws {
        let base = "views:\n  - type: table\n    name: T\n    summaries:\n      paginas: 'Sum'\n      \"nota\": \"Max\"\n"
        #expect(try summary("Average", "paginas", in: base) == base.replacingOccurrences(of: "'Sum'", with: "'Average'"))
        #expect(try summary("Min", "nota", in: base) == base.replacingOccurrences(of: "\"Max\"", with: "\"Min\""))
    }

    @Test func putsNewSummariesAfterTheColumns() throws {
        let base = "views:\n  - type: table\n    name: T\n    order: [file.name, autor]\n    sort:\n      - property: autor\n        direction: ASC\n    columnSize:\n      autor: 200\n"
        #expect(try summary("Filled", "autor", in: base)
            == base.replacingOccurrences(of: "ASC\n", with: "ASC\n    summaries:\n      autor: Filled\n"))
    }

    @Test func fillsAnEmptySummariesKey() throws {
        let base = "views:\n  - type: table\n    name: T\n    summaries: # vazio\n"
        #expect(try summary("Sum", "paginas", in: base) == base + "      paginas: Sum\n")
    }

    @Test func leavesMultiLineValuesElsewhereAlone() throws {
        let base = """
            formulas:
              longa: "if(lido,
            0, paginas)"
              bloco: |
                # parece comentário
                paginas * 2
            views:
              - type: table
                name: T

            """
        #expect(try summary("Sum", "paginas", in: base) == base + "    summaries:\n      paginas: Sum\n")
    }

    /// A flow mapping would have to change inside, and an alias would change every view that shares it, so
    /// these files are written again from the tree. They still mean the same with only that summary changed.
    @Test(arguments: [
        ("views:\n  - type: table\n    name: T\n    summaries: {paginas: Sum}\n", 0),
        ("views:\n  - &todos\n    type: table\n    name: T\n  - *todos\n", 1),
    ])
    func rewritesWhatLinesCantHold(_ base: String, view: Int) throws {
        let written = try BaseFileWriter.write(base) { root throws(BaseError) in try SummaryChange("Max", column: "nota", view: view, in: root) }
        #expect(written.rewritten)
        var expected = try BaseFile.parse(base)
        expected.views[view].summaries["nota"] = "Max"
        #expect(try BaseFile.parse(written.text) == expected)
    }
}
