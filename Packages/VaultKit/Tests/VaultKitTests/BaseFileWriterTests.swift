import Foundation
import Testing
@testable import VaultKit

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
