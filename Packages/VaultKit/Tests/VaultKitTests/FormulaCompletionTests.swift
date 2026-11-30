import Foundation
import Testing
@testable import VaultKit

/// Every entry in the catalog has to be something `RowEvaluation` runs, or the editor would suggest a
/// formula that fails.
@Suite struct FormulaCatalogTests {
    let catalog = FormulaCatalog.standard

    func row() throws -> RowEvaluation {
        let tree = try VaultScanner.scan(sampleVault)
        let base = try BaseFile.parse(try String(contentsOf: sampleVault.appending(path: "Leituras.base"), encoding: .utf8))
        let query = BaseQuery(base: base, basePath: "Leituras.base", records: tree.allFiles.map(BaseRecord.load), resolver: LinkResolver(tree: tree))
        return RowEvaluation(query: query, record: try #require(query.records.first { $0.item.name == "Duna" }))
    }

    func isUnknown(_ value: BaseValue) -> Bool {
        if case .error(let message) = value { message.hasPrefix("Unknown") } else { false }
    }

    @Test func runsEveryFunction() throws {
        let row = try row()
        for entry in catalog.functions {
            #expect(!isUnknown(row.evaluate(entry.name + "()")), "\(entry.name)")
            #expect(entry.receivers.isEmpty && !entry.isField, "\(entry.name)")
        }
    }

    @Test func runsEveryMethodAndField() throws {
        let row = try row()
        let samples: [FormulaCatalog.Entry.Receiver: String] = [
            .any: "'a'", .string: "'a'", .number: "1.5", .list: "[1, 2]", .date: "date('2026-11-30')",
            .duration: "duration('1d')", .file: "file", .link: "link('Duna')", .object: "note", .regex: "/a/",
        ]
        for entry in catalog.members + catalog.fileFields {
            #expect(!entry.receivers.isEmpty, "\(entry.name)")
            for receiver in entry.receivers {
                let source = samples[receiver]! + "." + entry.name + (entry.isField ? "" : "()")
                let value = row.evaluate(source)
                #expect(!isUnknown(value), "\(source)")
                // A field the evaluator doesn't know reads as nothing rather than as an error.
                if entry.isField { #expect(value != .null, "\(source)") }
            }
        }
    }

    @Test func namesEachEntryOnce() {
        for entries in [catalog.functions, catalog.members, catalog.fileFields] {
            #expect(Set(entries.map(\.name)).count == entries.count)
        }
    }

    @Test func insertsCallsOpenUnlessTheyTakeNothing() throws {
        let today = try #require(catalog.functions.first { $0.name == "today" })
        let round = try #require(catalog.members.first { $0.name == "round" })
        let length = try #require(catalog.members.first { $0.name == "length" })
        #expect(today.insertion == "today()")
        #expect(round.insertion == "round(")
        #expect(length.insertion == "length")
    }
}

@Suite struct FormulaCompletionTests {
    let properties = ["autor", "Ativo", "paginas", "Preço", "due-date", "true", "🏠 casa"]
    let formulas = ["restantes", "estrelas", "com espaço"]

    func suggestions(_ text: String) -> [FormulaCompletion] {
        FormulaCompletion.suggestions(for: text, properties: properties, formulas: formulas)
    }

    func labels(_ text: String) -> [String] { suggestions(text).map(\.label) }
    func texts(_ text: String) -> [String] { suggestions(text).map(\.text) }

    @Test func completesThePropertyBeingTyped() {
        #expect(texts("if(aut") == ["if(autor"])
        #expect(labels("a") == ["autor", "Ativo"])
        #expect(suggestions("pag").first == FormulaCompletion(label: "paginas", detail: "Property", text: "paginas", kind: .property))
    }

    @Test func ignoresCaseAndAccents() {
        #expect(texts("PRECO") == ["Preço"])
        #expect(texts("préç") == ["Preço"])
        #expect(texts("ATI") == ["Ativo"])
    }

    @Test func quotesPropertiesThatAreNotNames() {
        #expect(texts("due") == [#"note["due-date"]"#])
        #expect(texts("x + tr") == [#"x + note["true"]"#])
    }

    @Test func offersFormulasByTheirKey() {
        #expect(texts("rest") == ["formula.restantes"])
        #expect(labels("form") == ["formula.restantes", "formula.estrelas"])
        #expect(texts("formula.") == ["formula.restantes", "formula.estrelas"])
        #expect(texts("1 + formula.es") == ["1 + formula.estrelas"])
        // A key with a space can't follow `formula.`, so it isn't offered.
        #expect(!labels("formula.").contains("com espaço"))
    }

    /// A column's name often has nothing to do with its key, so typing what the header says finds it too.
    @Test func offersFormulasByTheirColumnName() {
        let names = ["situacao": "Status", "acrescimo": "Multa e juros"]
        func suggestions(_ text: String) -> [FormulaCompletion] {
            FormulaCompletion.suggestions(for: text, properties: [], formulas: ["situacao", "acrescimo", "brl"], formulaNames: names)
        }
        #expect(suggestions("Sta") == [FormulaCompletion(label: "formula.situacao", detail: "Status", text: "formula.situacao", kind: .formula)])
        #expect(suggestions("if(mul").map(\.text) == ["if(formula.acrescimo"])
        #expect(suggestions("formula.st").map(\.text) == ["formula.situacao"])
        #expect(suggestions("formula.").map(\.detail) == ["Status", "Multa e juros", "Formula"])
    }

    @Test func offersFileFieldsAndMethods() {
        #expect(labels("file.").prefix(3) == ["name", "basename", "path"])
        #expect(texts("file.na") == ["file.name"])
        #expect(texts("file.has") == ["file.hasTag(", "file.hasProperty(", "file.hasLink("])
        #expect(texts("this.file.fol") == ["this.file.folder"])
        #expect(texts("fil").prefix(3) == ["file(", "file.name", "file.basename"])
        #expect(texts("file").first == "file(")
    }

    /// `this` holds only the base's own file. A method after `this.` would be an error.
    @Test func offersTheFileAfterThis() {
        #expect(texts("this.") == ["this.file"])
        #expect(texts("this.f") == ["this.file"])
        #expect(texts("this.fl").isEmpty)
        #expect(texts("th") == ["this.file"])
    }

    @Test func offersMethodsAfterAValue() {
        #expect(texts("nota.ro") == ["nota.round("])
        #expect(texts("tags.len") == ["tags.length"])
        #expect(texts("autor.lower().tr") == ["autor.lower().trim()"])
        #expect(texts(#""a".lo"#) == [#""a".lower()"#])
        #expect(texts("(a + b).ab") == ["(a + b).abs()"])
        #expect(labels("x.rep") == ["repeat(count)", "replace(pattern, replacement)", "replaceAll(pattern, replacement)"])
        #expect(texts("note.au") == ["note.autor"])
    }

    @Test func insertsFunctionsReadyForArguments() {
        #expect(texts("tod") == ["today()"])
        #expect(texts("if(lido, dur") == ["if(lido, duration("])
        #expect(suggestions("rand").first?.label == "random()")
    }

    @Test func staysOutOfStringsAndRegexes() {
        #expect(texts(#"tipo == "liv"#).isEmpty)
        #expect(texts(#"'it\'s au"#).isEmpty)
        #expect(texts(#"html("<span style='au"#).isEmpty)
        #expect(texts("/au").isEmpty)
        #expect(texts("/a[/]au").isEmpty)
        #expect(texts("/a/.mat") == ["/a/.matches("])
        #expect(texts(#"'a' + au"#) == [#"'a' + autor"#])
        // After a value, `/` divides.
        #expect(texts("paginas / au") == ["paginas / autor"])
    }

    @Test func leavesNumbersAlone() {
        #expect(texts("1").isEmpty)
        #expect(texts("1.5").isEmpty)
        #expect(texts("3.").isEmpty)
        #expect(texts("3.ro") == ["3.round("])
    }

    @Test func needsSomethingTyped() {
        #expect(texts("").isEmpty)
        #expect(texts("if(").isEmpty)
        #expect(texts("a + ").isEmpty)
        #expect(texts("(.").isEmpty)
    }

    @Test func skipsWhatIsAlreadyThere() {
        #expect(texts("autor").isEmpty)
        #expect(texts("formula.restantes").isEmpty)
    }

    @Test func givesAtMostEight() {
        #expect(suggestions("file.").count == FormulaCompletion.limit)
        #expect(suggestions("x.").count == FormulaCompletion.limit)
    }
}

/// Every prefix of every formula in the real bases: the completions stay out of a string or regex exactly
/// when the lexer says the prefix ends inside one.
@Suite struct FormulaCompletionDryRunTests {
    func formulas() throws -> [String] {
        let fixture = try BaseFile.parse(try String(contentsOf: sampleVault.appending(path: "Leituras.base"), encoding: .utf8))
        var formulas = Array(fixture.formulas.values) + Array(fixture.summaries.values)
        if let realVault {
            for path in try FileManager.default.subpathsOfDirectory(atPath: realVault.path) where path.hasSuffix(".base") {
                let base = try BaseFile.parse(try String(contentsOf: realVault.appending(path: path), encoding: .utf8))
                formulas += base.formulas.values
                formulas += base.summaries.values
            }
        }
        return formulas
    }

    @Test func knowsWhenAPrefixIsInsideALiteral() throws {
        var prefixes = 0
        for formula in try formulas() {
            var prefix = ""
            for character in formula {
                prefix.append(character)
                let unclosed: Bool
                do {
                    _ = try BaseExpression.parse(prefix)
                    unclosed = false
                } catch {
                    unclosed = error.message.hasPrefix("Unclosed")
                }
                #expect(FormulaCompletion.endsInsideLiteral(prefix) == unclosed, "\(prefix)")
                if unclosed {
                    #expect(FormulaCompletion.suggestions(for: prefix + "a", properties: ["autor"], formulas: ["a"]).isEmpty, "\(prefix)")
                }
                prefixes += 1
            }
        }
        print("dry run: \(prefixes) formula prefixes")
    }
}
