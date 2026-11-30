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

func formula(_ name: String, _ expression: String, in base: String, sourceLocation: SourceLocation = #_sourceLocation) throws -> String {
    try edited(base, sourceLocation: sourceLocation) { root throws(BaseError) in try FormulaChange(name, expression: expression, in: root) }
}

func displayName(_ name: String?, _ column: String, in base: String, sourceLocation: SourceLocation = #_sourceLocation) throws -> String {
    try edited(base, sourceLocation: sourceLocation) { root throws(BaseError) in try DisplayNameChange(name, column: column, in: root) }
}

func column(_ key: String, view: Int = 0, in base: String, sourceLocation: SourceLocation = #_sourceLocation) throws -> String {
    try edited(base, sourceLocation: sourceLocation) { root throws(BaseError) in try ColumnChange(key, view: view, in: root) }
}

func removingFormula(_ name: String, in base: String, sourceLocation: SourceLocation = #_sourceLocation) throws -> String {
    try edited(base, sourceLocation: sourceLocation) { root throws(BaseError) in RemoveFormulaChange(name, in: root) }
}

/// Strings YAML would read as something else if they were written plain, or that break a line's layout.
let trickyScalars = [
    "123", "-1", "1.50", "1e5", "0x1F", ".5", "+.5", "+.5e3", "true", "yes", "NO", "null", "~", "<<", "=", "2026-01-01",
    "2026-01-01T10:00:00Z", "10:30", "'aspas", "\"duplas", "[lista]", "{mapa}", "!lido", "-traço", "*estrela",
    "&e", "#hash", "%pct", "@arroba", "`crase", "|barra", ">maior", "?q", "a: b", "a #b", "termina:", "a,b",
    "it's", "  espaços  ", "", "tab\there", "sino\u{7}", "emoji 📅 👨‍👩‍👧", "é a ação",
    #"/\d+\.\d{2}/g.test(valor)"#,
    #"valor.toString().replace(/\B(?=(\d{3})+(?!\d))/g, ".")"#,
    #"html("<span style='color:#fff'>" + status + "</span>")"#,
]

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

    /// A `---` that starts the document stays, and comments right under it still describe the whole file.
    @Test func keepsADocumentStartMarker() throws {
        let base = "---\n# Leituras\nviews:\n  - type: table # main\n    name: T\n"
        #expect(try summary("Sum", "a", in: base) == base + "    summaries:\n      a: Sum\n")
        #expect(try formula("dobro", "x * 2", in: base)
            == "---\n# Leituras\nformulas:\n  dobro: 'x * 2'\nviews:\n  - type: table # main\n    name: T\n")
        #expect(try formula("dobro", "x * 2", in: "--- # base\nviews: []\n") == "--- # base\nformulas:\n  dobro: 'x * 2'\nviews: []\n")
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

    /// Obsidian writes `summaries: {}` for a view without summaries, and the other values that hold
    /// nothing take new lines under them the same way.
    @Test(arguments: ["{}", "{ }", "[]", "null", "~"])
    func fillsAKeyThatHoldsNothing(_ nothing: String) throws {
        let view = "# c\nviews:\n  - type: table\n    name: T\n    summaries: \(nothing) # vazio\n    columnSize: {}\n"
        #expect(try summary("Sum", "paginas", in: view)
            == "# c\nviews:\n  - type: table\n    name: T\n    summaries: # vazio\n      paginas: Sum\n    columnSize: {}\n")

        #expect(try formula("dobro", "x * 2", in: "# c\nformulas: \(nothing)\nviews: []\n") == "# c\nformulas:\n  dobro: 'x * 2'\nviews: []\n")
        #expect(try displayName("Autor", "autor", in: "# c\nproperties: \(nothing)\nviews: []\n")
            == "# c\nproperties:\n  autor:\n    displayName: Autor\nviews: []\n")
        #expect(try displayName("Autor", "autor", in: "properties:\n  autor: \(nothing)\n") == "properties:\n  autor:\n    displayName: Autor\n")

        // An empty flow list is still a list, and takes its items in place.
        let order = "views:\n  - type: table\n    order: \(nothing)\n"
        #expect(try column("autor", in: order) == (nothing == "[]"
            ? "views:\n  - type: table\n    order: [file.name, autor]\n"
            : "views:\n  - type: table\n    order:\n      - file.name\n      - autor\n"))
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

@Suite struct BaseFormulaLineTests {
    let source = try! String(contentsOf: sampleVault.appending(path: "Leituras.base"), encoding: .utf8)

    @Test func replacesOnlyThatLine() throws {
        #expect(try formula("restantes", "if(lido, 0, paginas * 2)", in: source)
            == source.replacingOccurrences(of: "'if(lido, 0, paginas)'", with: "'if(lido, 0, paginas * 2)'"))
        #expect(try BaseFileWriter.settingFormula("restantes", to: "if(lido, 0, paginas)", in: source) == source)
    }

    /// Bases read formulas and summary names as text, so a plain `10` already holds "10", but `1.50`
    /// reads as 1.5 and needs quotes to keep its zero.
    @Test func leavesValuesThatAlreadyReadTheSame() throws {
        let base = "formulas:\n  x: 10\n  y: true\n  z: 1.50\nviews:\n  - type: table\n    summaries:\n      a: 10\n"
        #expect(try BaseFileWriter.settingFormula("x", to: "10", in: base) == base)
        #expect(try BaseFileWriter.settingFormula("y", to: "true", in: base) == base)
        #expect(try BaseFileWriter.settingSummary("10", forColumn: "a", inView: 0, of: base) == base)
        #expect(try formula("z", "1.50", in: base) == base.replacingOccurrences(of: "z: 1.50", with: "z: '1.50'"))
    }

    @Test func addsANewFormulaLast() throws {
        #expect(try formula("dobro", "paginas * 2", in: source)
            == source.replacingOccurrences(of: "repeat(nota), \"\")'\n", with: "repeat(nota), \"\")'\n  dobro: 'paginas * 2'\n"))
    }

    @Test func keepsAPlainExpressionPlain() throws {
        let base = "formulas:\n  brl: valor * 2 # reais\nviews: []\n"
        #expect(try formula("brl", "valor * 3", in: base) == "formulas:\n  brl: valor * 3 # reais\nviews: []\n")
        #expect(try formula("brl", "\"R$ \" + valor", in: base) == "formulas:\n  brl: '\"R$ \" + valor' # reais\nviews: []\n")
    }

    @Test func turnsLineBreaksIntoSpaces() throws {
        let changed = try formula("restantes", "if(lido,\n1,\r\npaginas)", in: source)
        #expect(changed == source.replacingOccurrences(of: "'if(lido, 0, paginas)'", with: "'if(lido, 1, paginas)'"))
    }

    @Test func addsFormulasWhereObsidianPutsThem() throws {
        let afterFilters = "filters: 'tipo == \"livro\"'\n\nviews:\n  - type: table\n    name: T\n"
        #expect(try formula("dobro", "paginas * 2", in: afterFilters)
            == "filters: 'tipo == \"livro\"'\nformulas:\n  dobro: 'paginas * 2'\n\nviews:\n  - type: table\n    name: T\n")

        let beforeViews = "# Leituras\n\n# As tabelas\nviews:\n    - type: table\n      name: T\n      groupBy:\n          property: autor\n"
        #expect(try formula("dobro", "paginas * 2", in: beforeViews)
            == "# Leituras\n\nformulas:\n    dobro: 'paginas * 2'\n# As tabelas\nviews:\n    - type: table\n      name: T\n      groupBy:\n          property: autor\n")

        #expect(try formula("dobro", "paginas * 2", in: "") == "formulas:\n  dobro: 'paginas * 2'\n")
        #expect(try formula("dobro", "paginas * 2", in: "formulas:\n") == "formulas:\n  dobro: 'paginas * 2'\n")
    }

    @Test func keepsCommentsAndCRLF() throws {
        let base = "# Contas\r\nformulas:\r\n  # em reais\r\n  brl: 'valor * 2'\r\n\r\nviews:\r\n  - type: table\r\n    name: T\r\n"
        #expect(try formula("brl", "valor * 3", in: base) == base.replacingOccurrences(of: "'valor * 2'", with: "'valor * 3'"))
        #expect(try formula("mes", "data.format(\"MM\")", in: base)
            == base.replacingOccurrences(of: "'valor * 2'\r\n", with: "'valor * 2'\r\n  mes: 'data.format(\"MM\")'\r\n"))
    }

    /// A value over several lines can't be swapped line by line, so the file is written again from the tree.
    @Test(arguments: [
        "formulas:\n  longa: |\n    if(lido,\n      0)\n  curta: 'x' # fica\nviews: []\n",
        "formulas:\n  longa: \"if(lido,\n    0)\"\n  curta: 'x' # fica\nviews: []\n",
        "formulas:\n  longa: if(lido,\n    0)\n  curta: 'x' # fica\nviews: []\n",
    ])
    func rewritesAValueOverSeveralLines(_ base: String) throws {
        let replaced = try BaseFileWriter.write(base) { root throws(BaseError) in try FormulaChange("longa", expression: "if(lido, 1)", in: root) }
        #expect(replaced.rewritten)
        #expect(try BaseFile.parse(replaced.text).formulas == ["longa": "if(lido, 1)", "curta": "x"])

        let removed = try BaseFileWriter.write(base) { root throws(BaseError) in RemoveFormulaChange("longa", in: root) }
        #expect(removed.rewritten)
        #expect(try BaseFile.parse(removed.text).formulas == ["curta": "x"])

        // Changing another formula leaves the long one as it is.
        #expect(try formula("curta", "y", in: base) == base.replacingOccurrences(of: "'x'", with: "'y'"))
    }

    /// A value over several lines reads back with its line breaks. Saving that same text again, as an
    /// editor does when nothing changed, gives back the same bytes.
    @Test func keepsAnUnchangedValueOverSeveralLines() throws {
        let base = """
            # Projetos
            filters:
              and:
                - file.inFolder("Projects") # só projetos
            formulas:
              folder_list: |-
                [
                  ["Write/01 Drafts", "✏️"],
                  ["/",               "🏡"]
                ]
              total: |
                if(funds, length(funds), 0)
              dobro: >
                total
                * 2
              aspas: "if(lido,
                0)"
              plana: if(lido,
                0)
            properties:
              formula.total:
                displayName: |
                  Total
            views:
              - type: table
                summaries:
                  formula.total: |
                    Sum

            """
        let parsed = try BaseFile.parse(base)
        #expect(parsed.formulas["total"] == "if(funds, length(funds), 0)\n")
        for (name, expression) in parsed.formulas {
            #expect(try formula(name, expression, in: base) == base, "\(name)")
        }
        #expect(try displayName(parsed.displayNames["formula.total"], "formula.total", in: base) == base)
        #expect(try summary(parsed.views[0].summaries["formula.total"], "formula.total", in: base) == base)
    }

    @Test(arguments: trickyScalars)
    func readsBackTheSameExpression(_ expression: String) throws {
        let changed = try formula("novo", expression, in: source)
        #expect(try BaseFile.parse(changed).formulas["novo"] == expression)
        // Single quotes hold everything but control characters, which need double quotes and escapes.
        let line = changed.split(separator: "\n").first { $0.hasPrefix("  novo: ") }
        #expect(line?.dropFirst(8).first == (expression.contains("\u{7}") ? "\"" : "'"))

        let replaced = try formula("restantes", expression, in: source)
        #expect(try BaseFile.parse(replaced).formulas["restantes"] == expression)
        #expect(replaced.split(separator: "\n").count == source.split(separator: "\n").count)
    }
}

@Suite struct BaseDisplayNameLineTests {
    let source = try! String(contentsOf: sampleVault.appending(path: "Leituras.base"), encoding: .utf8)

    @Test func changesOnlyThatName() throws {
        #expect(try displayName("Escritor", "autor", in: source)
            == source.replacingOccurrences(of: "displayName: Autor\n", with: "displayName: Escritor\n"))
        #expect(try BaseFileWriter.settingDisplayName("Autor", forColumn: "autor", in: source) == source)
    }

    /// Yams reads `+.5` as text, but Obsidian reads YAML 1.2, where it's a number.
    @Test func quotesWhatObsidianReadsAsANumber() throws {
        #expect(try displayName("+.5", "autor", in: source)
            == source.replacingOccurrences(of: "displayName: Autor\n", with: "displayName: '+.5'\n"))
    }

    @Test func removesTheColumnWithItsLastSetting() throws {
        #expect(try displayName(nil, "nota", in: source)
            == source.replacingOccurrences(of: "  nota:\n    displayName: Nota\n", with: ""))

        let one = "properties:\n  autor:\n    displayName: Autor\nviews: []\n"
        #expect(try displayName(nil, "autor", in: one) == "views: []\n")

        let more = "properties:\n  autor:\n    displayName: Autor\n    width: 200\nviews: []\n"
        #expect(try displayName(nil, "autor", in: more) == "properties:\n  autor:\n    width: 200\nviews: []\n")
        #expect(try BaseFileWriter.settingDisplayName(nil, forColumn: "editora", in: more) == more)
    }

    @Test func addsANewColumnLast() throws {
        #expect(try displayName("Dobro", "formula.dobro", in: source)
            == source.replacingOccurrences(of: "    displayName: Estrelas\n", with: "    displayName: Estrelas\n  formula.dobro:\n    displayName: Dobro\n"))
    }

    @Test func findsColumnsWrittenWithTheirPrefix() throws {
        let base = "properties:\n  note.data:\n    displayName: Vencimento\nviews: []\n"
        #expect(try displayName("Data", "data", in: base) == base.replacingOccurrences(of: "Vencimento", with: "Data"))
    }

    @Test func addsPropertiesAfterTheFormulas() throws {
        let base = "summaries:\n  Σ: values.sum()\nfilters:\n  and:\n    - file.inFolder(\"Contas\")\nformulas:\n  brl: valor * 2\nviews:\n  - type: table\n    name: T\n"
        #expect(try displayName("Valor", "formula.brl", in: base)
            == base.replacingOccurrences(of: "valor * 2\n", with: "valor * 2\nproperties:\n  formula.brl:\n    displayName: Valor\n"))
    }

    @Test func fillsEmptyKeys() throws {
        #expect(try displayName("Autor", "autor", in: "properties:\n") == "properties:\n  autor:\n    displayName: Autor\n")
        #expect(try displayName("Autor", "autor", in: "properties:\n  autor:\n") == "properties:\n  autor:\n    displayName: Autor\n")
    }

    @Test(arguments: trickyScalars)
    func readsBackTheSameName(_ name: String) throws {
        #expect(try BaseFile.parse(displayName(name, "autor", in: source)).displayNames["autor"] == name)
        #expect(try BaseFile.parse(displayName(name, "editora", in: source)).displayNames["editora"] == name)
        #expect(try BaseFile.parse(summary(name, "paginas", in: source)).views[0].summaries["paginas"] == name)
    }
}

@Suite struct BaseColumnLineTests {
    let source = try! String(contentsOf: sampleVault.appending(path: "Leituras.base"), encoding: .utf8)

    @Test func appendsToABlockList() throws {
        #expect(try column("nota", view: 1, in: source)
            == source.replacingOccurrences(of: "      - paginas\n    summaries:\n      paginas: Average", with: "      - paginas\n      - nota\n    summaries:\n      paginas: Average"))
        let indentless = "views:\n- type: table\n  order:\n  - autor # primeiro\n  # - nota\n"
        #expect(try column("paginas", in: indentless) == "views:\n- type: table\n  order:\n  - autor # primeiro\n  - paginas\n  # - nota\n")
    }

    @Test func appendsInsideAFlowList() throws {
        let base = "views:\n  - type: table\n    order: [file.name, note.autor] # colunas\n"
        #expect(try column("formula.dobro", in: base) == base.replacingOccurrences(of: "note.autor]", with: "note.autor, formula.dobro]"))
        let tight = "views:\r\n  - type: table\r\n    order: [ a,'b' ]\r\n"
        #expect(try column("c, d", in: tight) == "views:\r\n  - type: table\r\n    order: [ a,'b','c, d' ]\r\n")
        #expect(try column("autor", in: "views:\n  - type: table\n    order: []\n") == "views:\n  - type: table\n    order: [file.name, autor]\n")
    }

    @Test func startsANewOrderWithTheName() throws {
        let base = "views:\n  - type: table\n    name: T\n    groupBy:\n      property: autor\n    sort:\n      - property: nota\n"
        #expect(try column("autor", in: base)
            == base.replacingOccurrences(of: "      property: autor\n", with: "      property: autor\n    order:\n      - file.name\n      - autor\n"))
        let flat = "views:\n- type: table\n  order:\n"
        #expect(try column("autor", in: flat + "  sort:\n  - property: nota\n") == flat + "  - file.name\n  - autor\n  sort:\n  - property: nota\n")
        #expect(try column("file.name", in: "views:\n  - type: table\n") == "views:\n  - type: table\n    order:\n      - file.name\n")
    }

    /// A view's new keys go where Obsidian has them: `order` after `filters` and `groupBy`, and `summaries`
    /// after `sort` and `limit`.
    @Test func putsNewViewKeysWhereObsidianDoes() throws {
        let base = "views:\n  - type: table\n    name: T\n    filters: 'nota > 3'\n    groupBy:\n      property: autor\n      direction: ASC\n    sort:\n      - property: nota\n        direction: DESC\n    limit: 10\n    columnSize:\n      file.name: 200\n"
        #expect(try column("autor", in: base)
            == base.replacingOccurrences(of: "direction: ASC\n", with: "direction: ASC\n    order:\n      - file.name\n      - autor\n"))
        #expect(try summary("Sum", "nota", in: base)
            == base.replacingOccurrences(of: "limit: 10\n", with: "limit: 10\n    summaries:\n      nota: Sum\n"))

        // In a view written in the order of Obsidian's help, a new key goes after the last key that comes before it.
        let help = "views:\n  - type: table\n    name: T\n    limit: 10\n    groupBy:\n      property: autor\n    filters: 'nota > 3'\n"
        #expect(try column("autor", in: help) == help + "    order:\n      - file.name\n      - autor\n")
        #expect(try summary("Sum", "nota", in: help + "    order:\n      - nota\n")
            == help + "    order:\n      - nota\n    summaries:\n      nota: Sum\n")
    }

    @Test func leavesAColumnThatsThere() throws {
        #expect(try BaseFileWriter.addingColumn("autor", toView: 0, of: source) == source)
        let prefixed = "views:\n  - type: table\n    order: [note.autor]\n"
        #expect(try BaseFileWriter.addingColumn("autor", toView: 0, of: prefixed) == prefixed)
    }

    @Test func keepsAHashInsideAFlowItem() throws {
        let base = "# colunas\nviews:\n  - type: table\n    order: [file.name]\n"
        let added = try column("c#", in: base)
        #expect(added == base.replacingOccurrences(of: "[file.name]", with: "[file.name, c#]"))
        #expect(try column("x", in: added) == base.replacingOccurrences(of: "[file.name]", with: "[file.name, c#, x]"))

        let formula = "# colunas\nformulas:\n  c#: '1'\nviews:\n  - type: table\n    order: [file.name, formula.c#]\n"
        #expect(try removingFormula("c#", in: formula) == "# colunas\nviews:\n  - type: table\n    order: [file.name]\n")
    }

    @Test func rewritesAListOverSeveralLines() throws {
        let base = "views:\n  - type: table\n    order: [file.name,\n      autor]\n"
        let written = try BaseFileWriter.write(base) { root throws(BaseError) in try ColumnChange("nota", view: 0, in: root) }
        #expect(written.rewritten)
        #expect(try BaseFile.parse(written.text).views[0].order == ["file.name", "autor", "nota"])
    }

    @Test(arguments: trickyScalars)
    func readsBackTheSameKey(_ key: String) throws {
        #expect(try BaseFile.parse(column(key, view: 1, in: source)).views[1].order.last == key)
        let flow = "views:\n  - type: table\n    order: [file.name]\n"
        #expect(try BaseFile.parse(column(key, in: flow)).views[0].order == ["file.name", key])
    }
}

@Suite struct BaseRemoveFormulaLineTests {
    let source = try! String(contentsOf: sampleVault.appending(path: "Leituras.base"), encoding: .utf8)

    @Test func removesEveryLineThatNamesIt() throws {
        let removed = try removingFormula("restantes", in: source)
        var expected = source
        for line in ["  restantes: 'if(lido, 0, paginas)'\n", "  formula.restantes:\n    displayName: Restantes\n",
                     "      - formula.restantes\n", "      formula.restantes: Sum\n"] {
            #expect(expected.contains(line))
            expected = expected.replacingOccurrences(of: line, with: "")
        }
        #expect(removed == expected)
        #expect(try BaseFileWriter.removingFormula("inexistente", from: source) == source)
    }

    @Test func matchesTheWholeName() throws {
        let base = """
            formulas:
              brl: valor * 2
              brl_pago: valor_pago * 2
            properties:
              formula.brl:
                displayName: Valor
              formula.brl_pago:
                displayName: Pago
            views:
              - type: table
                name: Todas
                order: [data, formula.brl, formula.brl_pago]
                summaries:
                  formula.brl: Σ
                  formula.brl_pago: Σ

            """
        #expect(try removingFormula("brl", in: base) == """
            formulas:
              brl_pago: valor_pago * 2
            properties:
              formula.brl_pago:
                displayName: Pago
            views:
              - type: table
                name: Todas
                order: [data, formula.brl_pago]
                summaries:
                  formula.brl_pago: Σ

            """)
    }

    @Test func removesSortItemsAndGroups() throws {
        let base = """
            formulas:
              mes: data.format("YYYY-MM") # mês
            views:
              - type: table
                name: Por mês
                groupBy:
                  property: formula.mes
                  direction: ASC
                order:
                  - formula.mes
                sort:
                  - property: data
                    direction: DESC
                  - {property: formula.mes, direction: ASC}
              - type: table
                name: Outra
                order: [formula.mes]
                sort:
                  - property: formula.mes

            """
        #expect(try removingFormula("mes", in: base) == """
            views:
              - type: table
                name: Por mês
                sort:
                  - property: data
                    direction: DESC
              - type: table
                name: Outra

            """)
    }

    @Test func keepsCommentsAndCRLF() throws {
        let base = "# Contas\r\nformulas:\r\n  brl: valor # reais\r\n  # outra\r\n  mes: data\r\n\r\nviews:\r\n  - type: table\r\n    order:\r\n      - formula.brl # valor\r\n      - data\r\n"
        #expect(try removingFormula("brl", in: base)
            == "# Contas\r\nformulas:\r\n  # outra\r\n  mes: data\r\n\r\nviews:\r\n  - type: table\r\n    order:\r\n      - data\r\n")
    }

    /// Without a final line break, removing the last lines takes the break before them, even when the lines
    /// above go too.
    @Test func keepsAMissingFinalLineBreak() throws {
        let base = "# fica\nformulas:\n  x: '1'\n  y: '2'\nviews:\n  - type: table\n    order:\n      - a\n      - formula.x\n    summaries:\n      formula.x: Sum"
        #expect(try removingFormula("x", in: base) == "# fica\nformulas:\n  y: '2'\nviews:\n  - type: table\n    order:\n      - a")
        let last = "views:\n  - type: table\nformulas:\n  x: '1'\nproperties:\n  formula.x:\n    displayName: X"
        #expect(try removingFormula("x", in: last) == "views:\n  - type: table")
    }

    @Test func rewritesWhenAFlowMappingHoldsIt() throws {
        let base = "formulas:\n  x: '1'\n  y: '2'\nviews:\n  - type: table\n    summaries: {formula.x: Sum, formula.y: Sum}\n"
        let written = try BaseFileWriter.write(base) { root throws(BaseError) in RemoveFormulaChange("x", in: root) }
        #expect(written.rewritten)
        let after = try BaseFile.parse(written.text)
        #expect(after.formulas == ["y": "2"])
        #expect(after.views[0].summaries == ["formula.y": "Sum"])
    }
}

/// What the full rewrite writes when a change can't be made line by line.
@Suite struct BaseFileRewriteTests {
    @Test func keepsEmojiAndIndentsLists() throws {
        let base = """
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
                summaries: {valor: Sum}

            """
        let written = try BaseFileWriter.write(base) { root throws(BaseError) in try SummaryChange("Filled", column: "📅 data", view: 0, in: root) }
        #expect(written.rewritten)
        #expect(written.text == base.replacingOccurrences(of: "    summaries: {valor: Sum}\n", with: "    summaries:\n      valor: Sum\n      📅 data: Filled\n"))
    }

    /// Yams writes a string that looks like a number without quotes unless its style says otherwise, so
    /// every new value carries the style its line edit would use.
    @Test(arguments: trickyScalars)
    func writesValuesThatReadBackTheSame(_ value: String) throws {
        let formulas = try BaseFileWriter.write("formulas: {a: '1'}\n") { root throws(BaseError) in try FormulaChange("x", expression: value, in: root) }
        #expect(formulas.rewritten)
        #expect(try BaseFile.parse(formulas.text).formulas == ["a": "1", "x": value])

        let names = try BaseFileWriter.write("properties: {autor: {displayName: A}}\n") { root throws(BaseError) in try DisplayNameChange(value, column: "nota", in: root) }
        #expect(names.rewritten)
        #expect(try BaseFile.parse(names.text).displayNames == ["autor": "A", "nota": value])

        let views = "views:\n  - type: table\n    order: [a,\n      b]\n    summaries: {a: Sum}\n"
        let summaries = try BaseFileWriter.write(views) { root throws(BaseError) in try SummaryChange(value, column: "b", view: 0, in: root) }
        #expect(summaries.rewritten)
        #expect(try BaseFile.parse(summaries.text).views[0].summaries == ["a": "Sum", "b": value])

        let columns = try BaseFileWriter.write(views) { root throws(BaseError) in try ColumnChange(value, view: 0, in: root) }
        #expect(columns.rewritten)
        #expect(try BaseFile.parse(columns.text).views[0].order == ["a", "b", value])
    }
}
