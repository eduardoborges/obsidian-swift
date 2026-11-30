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

    @Test func cutsALongFirstWord() throws {
        let base = try BaseFile.parse("")
        #expect(base.newFormulaKey(for: "Supercalifragilisticexpialidocious total") == "supercalifragilisticexpialidocio")
        #expect(base.newFormulaKey(for: "ValorTotalPagoEmDoisMilEVinteESeis") == "valortotalpagoemdoismilevinteese")
        #expect(base.newFormulaKey(for: "2026 Supercalifragilisticexpialidocious") == "f_2026")
        #expect(base.newFormulaKey(for: "12345678901234567890123456789012345") == "f_123456789012345678901234567890")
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

/// After a formula is deleted, the formulas that read it show an error, and the table says which.
@Suite struct FormulaUsersTests {
    let base = try! BaseFile.parse("""
        formulas:
          preco: valor * 2
          total: formula.preco * quantidade
          media: '[formula.preco, 1].mean()'
          rotulo: 'if(formula.preco > 10, "caro", "barato")'
          arredondado: formula.preco.round(2)
          negativo: '-formula.preco'
          texto: '"formula.preco"'
          pago: formula.preco_pago + 1
          outro: formula.precos.round()
          quebrada: 'formula.preco +'
          dobro: formula.total * 2
          ida: formula.volta + 1
          volta: formula.ida - 1
        properties:
          formula.total:
            displayName: Ágio
        """)

    @Test func findsTheFormulasThatReadIt() {
        #expect(base.formulas(using: "preco") == ["total", "arredondado", "dobro", "media", "negativo", "rotulo"])
    }

    /// `dobro` reads `total`, which reads `preco`, so it breaks too.
    @Test func findsTheFormulasThatReadItThroughAnother() {
        #expect(base.formulas(using: "total") == ["dobro"])
        #expect(base.formulas(using: "ida") == ["volta"])
    }

    @Test func ignoresTextAndLongerNames() {
        #expect(base.formulas(using: "precos") == ["outro"])
        #expect(base.formulas(using: "texto").isEmpty)
        #expect(base.formulas(using: "rotulo").isEmpty)
    }
}

/// A filter that reads a deleted formula stays in the file and leaves its view empty, so the table says which.
@Suite struct FilterUsersTests {
    let base = try! BaseFile.parse("""
        filters:
          and:
            - file.inFolder("Leituras")
        formulas:
          restantes: 'if(lido, 0, paginas)'
          dobro: formula.restantes * 2
          texto: '"formula.restantes"'
        views:
          - type: table
            name: Todos
          - type: table
            name: Na fila
            filters: 'formula.restantes > 0'
          - type: table
            name: Longos
            filters:
              not:
                - formula.dobro < 100
        """)

    @Test func findsTheViewsWhoseFiltersReadIt() {
        let restantes = base.filters(using: "restantes")
        #expect(!restantes.base)
        #expect(restantes.views == [1, 2])
        #expect(base.filters(using: "dobro").views == [2])
        #expect(base.filters(using: "texto").views.isEmpty)
    }

    @Test func findsTheBaseFilters() throws {
        let base = try BaseFile.parse("filters: 'formula.x != null'\nformulas:\n  x: '1'\nviews:\n  - type: table\n")
        #expect(base.filters(using: "x").base)
        #expect(base.filters(using: "x").views.isEmpty)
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

    /// The file keeps a formula on one line, so the preview shows what the saved formula gives.
    @Test func showsWhatTheSavedFormulaGives() throws {
        let (_, query) = try query()
        let expression = "\"a\nb \" + autor"
        let preview = query.preview(expression, key: "nova", rows: ["Leituras/Duna.md"])
        #expect(preview.values == [.string("a b Frank Herbert")])

        let source = try String(contentsOf: sampleVault.appending(path: "Leituras.base"), encoding: .utf8)
        let saved = try BaseFile.parse(try BaseFileWriter.saving(BaseFormulaEdit(key: nil, name: "nova", expression: expression), inView: 0, of: source))
        #expect(query.preview(try #require(saved.formulas["nova"]), key: "nova", rows: ["Leituras/Duna.md"]) == preview)
    }

    @Test func givesNothingForAnEmptyExpression() throws {
        let (_, query) = try query()
        #expect(query.preview("  \n", key: "nova", rows: rows) == FormulaPreview(problem: nil, values: []))
    }

    /// A view's filter only hides rows. The editor offers the properties of every note in the base.
    @Test func listsThePropertiesOfTheBasesNotes() throws {
        func note(_ name: String, _ properties: [String: BaseValue]) -> BaseRecord {
            BaseRecord(
                item: VaultItem(url: URL(filePath: "/tmp/\(name).md"), path: "\(name).md", kind: .note, children: nil),
                properties: properties, tags: [], links: [], size: 0, created: nil, modified: nil
            )
        }
        let base = try BaseFile.parse("""
            filters: 'tipo == "livro"'
            views:
              - type: table
                name: Na fila
                filters: 'lido != true'
            """)
        let query = BaseQuery(base: base, basePath: "", records: [
            note("Duna", ["tipo": .string("livro"), "lido": .bool(false), "autor": .string("Herbert")]),
            note("Sapiens", ["tipo": .string("livro"), "lido": .bool(true), "obs": .string("relido")]),
            note("Treino", ["tipo": .string("nota"), "carga": .number(40)]),
        ], resolver: LinkResolver(tree: []))
        #expect(query.table(for: base.views[0]).rows.map(\.item.name) == ["Duna"])
        #expect(query.propertyKeys() == ["autor", "lido", "obs", "tipo"])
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

@Suite struct FormulaSavingTests {
    let source = try! String(contentsOf: sampleVault.appending(path: "Leituras.base"), encoding: .utf8)

    func saving(_ key: String?, _ name: String, _ expression: String, view: Int = 0) throws -> String {
        try BaseFileWriter.saving(BaseFormulaEdit(key: key, name: name, expression: expression), inView: view, of: source)
    }

    @Test func addsANewFormulaAtTheEndOfTheView() throws {
        let text = try saving(nil, "Preço médio", "paginas / 2")
        func adding(_ lines: String, after line: String, in text: String) -> String {
            text.replacingOccurrences(of: line + "\n", with: line + "\n" + lines)
        }
        var expected = adding("  preco_medio: 'paginas / 2'\n", after: #"  estrelas: 'if(nota, "★".repeat(nota), "")'"#, in: source)
        expected = adding("  formula.preco_medio:\n    displayName: Preço médio\n", after: "    displayName: Estrelas", in: expected)
        expected = adding("      - formula.preco_medio\n", after: "      - formula.restantes", in: expected)
        #expect(text == expected)

        let base = try BaseFile.parse(text)
        #expect(base.views[0].order.last == "formula.preco_medio")
        #expect(base.views[1].order.last == "paginas")
    }

    @Test func namesTheColumnOnlyWhenTheNameIsNotTheKey() throws {
        let base = try BaseFile.parse(try saving(nil, "dobro", "paginas * 2", view: 1))
        #expect(base.formulas["dobro"] == "paginas * 2")
        #expect(base.displayNames["formula.dobro"] == nil)
        #expect(base.views[1].order.last == "formula.dobro")
        #expect(base.views[0].order.last == "formula.restantes")
    }

    @Test func keepsAFormulaTheFileAlreadyHas() throws {
        // The table's base may be older than the file, which now has the key the name gives.
        let base = try BaseFile.parse(try saving(nil, "Restantes", "1"))
        #expect(base.formulas["restantes"] == "if(lido, 0, paginas)")
        #expect(base.formulas["restantes_2"] == "1")
        #expect(base.title(for: "formula.restantes_2") == "Restantes")
    }

    @Test func editsTheExpressionUnderTheSameKey() throws {
        let text = try saving("restantes", "Restantes", "if(lido, 0, paginas - 1)")
        #expect(text == source.replacingOccurrences(of: "'if(lido, 0, paginas)'", with: "'if(lido, 0, paginas - 1)'"))
    }

    @Test func renamesTheColumn() throws {
        let text = try saving("restantes", " Faltam ", "if(lido, 0, paginas)")
        #expect(text == source.replacingOccurrences(of: "displayName: Restantes", with: "displayName: Faltam"))
    }

    @Test(arguments: ["restantes", "", "  "])
    func dropsADisplayNameThatIsTheKeyOrEmpty(name: String) throws {
        let text = try saving("restantes", name, "if(lido, 0, paginas)")
        #expect(text == source.replacingOccurrences(of: "  formula.restantes:\n    displayName: Restantes\n", with: ""))
    }

    @Test func changesNothingWhenNothingChanged() throws {
        #expect(try saving("restantes", "Restantes", "if(lido, 0, paginas)") == source)
        // A formula goes on one line, so a line break typed in the editor becomes a space.
        #expect(try saving("restantes", "Restantes", "if(lido,\n  0, paginas)\n") == source.replacingOccurrences(of: "'if(lido, 0, paginas)'", with: "'if(lido,   0, paginas)'"))
        #expect(try saving("restantes", "Restantes", "  if(lido, 0, paginas)\n") == source)
    }

    @Test func refusesAFormulaThatDoesNotParse() {
        #expect(throws: BaseError.syntax("Unclosed string")) { try saving(nil, "Nova", "'abc") }
        #expect(throws: BaseError.syntax("The formula is empty.")) { try saving(nil, "Nova", " ") }
    }

    @Test func startsAnEditFromTheBase() throws {
        let base = try BaseFile.parse(source)
        let edit = BaseFormulaEdit("restantes", in: base)
        #expect(edit.key == "restantes" && edit.name == "Restantes" && edit.expression == "if(lido, 0, paginas)")
        #expect(!edit.hasChanges)
        let new = BaseFormulaEdit(nil, in: base)
        #expect(new.key == nil && new.name.isEmpty && new.expression.isEmpty)
        #expect(!new.hasChanges)
    }

    @Test func countsOnlyRealChanges() throws {
        var edit = BaseFormulaEdit("restantes", in: try BaseFile.parse(source))
        edit.name = " Restantes "
        edit.expression = "if(lido, 0, paginas)\n"
        #expect(!edit.hasChanges)
        edit.expression = "if(lido, 0, paginas - 1)"
        #expect(edit.expressionChanged && !edit.nameChanged)
    }

    @Test func savesOnlyANamedFormulaThatParses() {
        #expect(BaseFormulaEdit(key: nil, name: "Nova", expression: "1 + 1").canSave)
        #expect(!BaseFormulaEdit(key: nil, name: " ", expression: "1 + 1").canSave)
        #expect(!BaseFormulaEdit(key: nil, name: "Nova", expression: "").canSave)
        #expect(!BaseFormulaEdit(key: nil, name: "Nova", expression: "1 +").canSave)
    }
}

/// The file can change while the editor is open, in Obsidian or by a sync. Saving writes only what the
/// editor changed, onto the file as it is then.
@Suite struct FormulaChangedOnDiskTests {
    let loaded = try! String(contentsOf: sampleVault.appending(path: "Leituras.base"), encoding: .utf8)
    var onDisk: String { loaded.replacingOccurrences(of: "'if(lido, 0, paginas)'", with: "'if(lido, 0, paginas - 10)'") }

    func edit() throws -> BaseFormulaEdit {
        BaseFormulaEdit("restantes", in: try BaseFile.parse(loaded))
    }

    @Test func renamingKeepsAnExpressionChangedOnDisk() throws {
        var edit = try edit()
        edit.name = "Faltam"
        let base = try BaseFile.parse(try BaseFileWriter.saving(edit, inView: 0, of: onDisk))
        #expect(base.formulas["restantes"] == "if(lido, 0, paginas - 10)")
        #expect(base.title(for: "formula.restantes") == "Faltam")
    }

    @Test func editingTheExpressionKeepsANameChangedOnDisk() throws {
        var edit = try edit()
        edit.expression = "paginas"
        let renamed = loaded.replacingOccurrences(of: "displayName: Restantes", with: "displayName: Faltam")
        let base = try BaseFile.parse(try BaseFileWriter.saving(edit, inView: 0, of: renamed))
        #expect(base.formulas["restantes"] == "paginas")
        #expect(base.title(for: "formula.restantes") == "Faltam")
    }

    @Test func anUntouchedEditWritesNothingAndCatchesUp() throws {
        var edit = try edit()
        #expect(try BaseFileWriter.saving(edit, inView: 0, of: onDisk) == onDisk)
        edit.rebase(on: try BaseFile.parse(onDisk))
        #expect(edit.expression == "if(lido, 0, paginas - 10)")
        #expect(!edit.hasChanges)
    }

    @Test func catchingUpKeepsWhatWasTyped() throws {
        var edit = try edit()
        edit.name = "Faltam"
        edit.rebase(on: try BaseFile.parse(onDisk))
        #expect(edit.name == "Faltam")
        #expect(edit.expression == "if(lido, 0, paginas - 10)")
        #expect(edit.nameChanged && !edit.expressionChanged)
        #expect(try BaseFileWriter.saving(edit, inView: 0, of: onDisk) == onDisk.replacingOccurrences(of: "displayName: Restantes", with: "displayName: Faltam"))
    }

    @Test func refusesAFormulaRemovedOnDisk() throws {
        var edit = try edit()
        edit.name = "Faltam"
        let removed = try BaseFileWriter.removingFormula("restantes", from: loaded)
        edit.rebase(on: try BaseFile.parse(removed))
        #expect(edit.name == "Faltam" && edit.expression == "if(lido, 0, paginas)")
        #expect(throws: BaseError.invalidFile("The base no longer has the formula “restantes”, so the edit wasn't saved.")) {
            try BaseFileWriter.saving(edit, inView: 0, of: removed)
        }
    }

    /// The base reads only a text display name, so `2026` shows as the key. Changing only the expression keeps it in the file.
    @Test func keepsADisplayNameThatIsNotText() throws {
        let source = "formulas:\n  ano: 'paginas'\nproperties:\n  formula.ano:\n    displayName: 2026\n"
        var edit = BaseFormulaEdit("ano", in: try BaseFile.parse(source))
        edit.expression = "paginas * 2"
        #expect(try BaseFileWriter.saving(edit, inView: 0, of: source) == source.replacingOccurrences(of: "'paginas'", with: "'paginas * 2'"))
    }
}

/// Saves formulas into every real base, in memory.
@Suite struct FormulaSavingDryRunTests {
    @Test(.enabled(if: realVault != nil, "Needs a copy of a real vault"))
    func touchesOnlyTheFormulasLines() throws {
        let files = try FileManager.default.subpathsOfDirectory(atPath: realVault!.path).filter { $0.hasSuffix(".base") }.sorted()
        #expect(!files.isEmpty)
        for path in files {
            let text = try String(contentsOf: realVault!.appending(path: path), encoding: .utf8)
            let base = try BaseFile.parse(text)
            for (key, expression) in base.formulas {
                let edit = BaseFormulaEdit(key: key, name: base.title(for: "formula." + key), expression: expression)
                #expect(try BaseFileWriter.saving(edit, inView: 0, of: text) == text, "\(path): keep \(key)")
            }
            guard !base.views.isEmpty else { continue }

            let expression = base.formulas.values.max { $0.count < $1.count } ?? #"if(valor < 0, "-", "") + "R$ ""#
            let written = try BaseFileWriter.saving(BaseFormulaEdit(key: nil, name: "Preço médio", expression: expression), inView: 0, of: text)
            let key = base.newFormulaKey(for: "Preço médio")
            var expected = base
            expected.formulas[key] = expression
            expected.displayNames["formula." + key] = "Preço médio"
            if expected.views[0].order.isEmpty { expected.views[0].order = ["file.name"] }
            expected.views[0].order.append("formula." + key)
            #expect(try BaseFile.parse(written) == expected, "\(path)")

            // Only a flow list like `order: [a, b]` changes in place; everything else is a new line.
            let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
            let removed = written.split(separator: "\n", omittingEmptySubsequences: false).difference(from: lines).removals
            #expect(removed.allSatisfy { if case .remove(_, let line, _) = $0 { line.contains("order: [") } else { false } }, "\(path): \(removed)")
        }
    }
}
