import Foundation
import Testing
@testable import VaultKit

/// A base embedded in a note, as `![[Guias.base#Pendentes]]` or a ```base block, where `this` is the note.
@Suite struct BaseEmbedTests {
    let vault = SyntheticVault([
        "Guias.base": nil,
        "Empresa/Pendentes e pagos.md": "---\nstatus: aberto\nano: 2026\nfile: um texto\ntags: [empresa]\n---\nVer [[DAS outubro]].",
        "Empresa/Guias/DAS outubro.md": "---\nstatus: aberto\nempresa: \"[[Pendentes e pagos]]\"\n---\nVolta para [[Pendentes e pagos]].",
        "Empresa/Guias/DAS setembro.md": "---\nstatus: pago\nempresa: \"[[Outra]]\"\n---\n",
        "Outra.md": "",
    ])

    private func evaluate(_ source: String, at path: String?, this: String?, base: String = "") -> BaseValue {
        let query = BaseQuery(base: try! BaseFile.parse(base), basePath: "Guias.base", records: vault.records, resolver: vault.resolver, thisPath: this)
        return RowEvaluation(query: query, record: path.map { path in query.records.first { $0.item.path == path }! }).evaluate(source)
    }

    @Test func readsTheEmbeddingNoteAsThis() {
        let note = "Empresa/Pendentes e pagos.md"
        #expect(evaluate("this.file.name", at: nil, this: note) == .string("Pendentes e pagos.md"))
        #expect(evaluate("this.file.path", at: nil, this: note) == .string(note))
        #expect(evaluate("this.file.folder", at: nil, this: note) == .string("Empresa"))
        #expect(evaluate("this.status", at: nil, this: note) == .string("aberto"))
        #expect(evaluate("this.ano + 1", at: nil, this: note) == .number(2027))
        #expect(evaluate("this['status']", at: nil, this: note) == .string("aberto"))
        #expect(evaluate("this.falta", at: nil, this: note) == .null)
    }

    /// As in Obsidian, `this` is the note's file, and what follows its dot reads the note's row: `this.note` its
    /// properties, `this.formula` the base's formulas worked out for it, and file methods the file.
    @Test func readsTheEmbeddingNoteAsARow() {
        let note = "Empresa/Pendentes e pagos.md"
        let formulas = """
            formulas:
              rotulo: status + "!"
              circular: this.formula.circular
            """
        #expect(evaluate("this.note.status", at: nil, this: note) == .string("aberto"))
        #expect(evaluate(#"this.note["ano"]"#, at: nil, this: note) == .number(2026))
        #expect(evaluate("this.formula.rotulo", at: "Empresa/Guias/DAS setembro.md", this: note, base: formulas) == .string("aberto!"))
        #expect(evaluate(#"this.formula["rotulo"]"#, at: nil, this: note, base: formulas) == .string("aberto!"))
        #expect(evaluate("formula.rotulo", at: "Empresa/Guias/DAS setembro.md", this: note, base: formulas) == .string("pago!"))
        #expect(evaluate("this.formula.circular", at: nil, this: note, base: formulas) == .error("Formula circular uses itself"))

        #expect(evaluate(#"this.hasTag("empresa")"#, at: nil, this: note) == .bool(true))
        #expect(evaluate(#"this.inFolder("Empresa")"#, at: nil, this: note) == .bool(true))
        #expect(evaluate("this.asLink()", at: nil, this: note) == evaluate("file.asLink()", at: note, this: nil))
        #expect(evaluate(#"file.hasLink(this)"#, at: "Empresa/Guias/DAS outubro.md", this: note) == .bool(true))
    }

    /// A property named `file` would otherwise hide the file, and `this.file` with it.
    @Test func keepsTheFileOverAPropertyNamedFile() {
        #expect(evaluate("this.file.name", at: nil, this: "Empresa/Pendentes e pagos.md") == .string("Pendentes e pagos.md"))
    }

    /// Opened on its own, a base is `this`, and it has no properties.
    @Test func readsTheBaseAsThisWhenOpenOnItsOwn() {
        #expect(evaluate("this.file.name", at: nil, this: nil) == .string("Guias.base"))
        #expect(evaluate("this.status", at: nil, this: nil) == .null)
    }

    /// The rows of an embed that keep the notes linked to the note around it.
    @Test func matchesLinksToTheEmbeddingNote() {
        let note = "Empresa/Pendentes e pagos.md"
        #expect(evaluate("file.hasLink(this.file)", at: "Empresa/Guias/DAS outubro.md", this: note) == .bool(true))
        #expect(evaluate("file.hasLink(this.file)", at: "Empresa/Guias/DAS setembro.md", this: note) == .bool(false))
        #expect(evaluate("empresa == this", at: "Empresa/Guias/DAS outubro.md", this: note) == .bool(true))
        #expect(evaluate("empresa == this.file", at: "Empresa/Guias/DAS outubro.md", this: note) == .bool(true))
        #expect(evaluate("empresa == this", at: "Empresa/Guias/DAS setembro.md", this: note) == .bool(false))
        #expect(evaluate("list(empresa).contains(this)", at: "Empresa/Guias/DAS outubro.md", this: note) == .bool(true))
        #expect(evaluate("file.backlinks.contains(this)", at: "Empresa/Guias/DAS outubro.md", this: note) == .bool(true))
    }

    /// A filter over `this` keeps the rows that match the note's own property.
    @Test func filtersRowsByTheEmbeddingNotesProperty() throws {
        let base = try BaseFile.parse("""
            filters:
              and:
                - file.inFolder("Empresa/Guias")
                - status == this.status
            views:
              - type: table
                name: Iguais
              - type: table
                name: Pela nota
                filters: status == this.note.status
            """)
        let query = BaseQuery(base: base, basePath: "Guias.base", records: vault.records, resolver: vault.resolver, thisPath: "Empresa/Pendentes e pagos.md")
        #expect(query.table(for: base.views[0]).rows.map(\.item.name) == ["DAS outubro"])
        #expect(query.table(for: base.views[1]).rows.map(\.item.name) == ["DAS outubro"])
        // A change to the base keeps the note as `this`.
        #expect(query.with(base).table(for: base.views[0]).rows.map(\.item.name) == ["DAS outubro"])

        // The note's property changes, and the rows follow.
        let note = try #require(query.recordsByPath["Empresa/Pendentes e pagos.md"]).item
        query.replace(BaseRecord(item: note, text: "---\nstatus: pago\n---\n", size: 0, created: nil, modified: nil))
        #expect(query.table(for: base.views[0]).rows.map(\.item.name) == ["DAS setembro"])
        #expect(query.table(for: base.views[1]).rows.map(\.item.name) == ["DAS setembro"])
    }

    /// A note the table just made stays in it while the filters leave it out, and stays through a change to the base.
    @Test func keepsTheRowsTheTableMade() throws {
        let base = try BaseFile.parse("filters: status == \"pago\"\nviews:\n  - type: table\n    name: Pagos\n")
        let query = BaseQuery(base: base, basePath: "Guias.base", records: vault.records, resolver: vault.resolver)
        #expect(query.table(for: base.views[0]).rows.map(\.item.name) == ["DAS setembro"])

        query.keptPaths = ["Pagos": ["Empresa/Guias/DAS outubro.md"]]
        #expect(Set(query.table(for: base.views[0]).rows.map(\.item.name)) == ["DAS setembro", "DAS outubro"])
        #expect(Set(query.with(base).table(for: base.views[0]).rows.map(\.item.name)) == ["DAS setembro", "DAS outubro"])
    }

    /// A made row stays only in the view that made it. In the base's other views, the filters decide as for any note.
    @Test func keepsAMadeRowOnlyInTheViewThatMadeIt() throws {
        let base = try BaseFile.parse("""
            views:
              - type: table
                name: Pagos
                filters: status == "pago"
              - type: table
                name: Pendentes
                filters: status != "pago"
            """)
        let query = BaseQuery(base: base, basePath: "Guias.base", records: vault.records, resolver: vault.resolver)
        query.keptPaths = ["Pagos": ["Empresa/Guias/DAS setembro.md"]]

        #expect(query.table(for: base.views[0]).rows.map(\.item.name) == ["DAS setembro"])
        #expect(!query.table(for: base.views[1]).rows.map(\.item.name).contains("DAS setembro"))
    }

    /// The rows a view made follow its name when it's renamed, and back again when Undo puts the name back.
    @Test func keepsAViewsMadeRowsThroughARenameAndItsUndo() throws {
        let before = try BaseFile.parse("views:\n  - type: table\n    name: Todos\n  - type: table\n    name: Na fila\n")
        let renamed = try BaseFile.parse("views:\n  - type: table\n    name: Todos\n  - type: table\n    name: Fila Y\n")
        let made: [String: Set<String>] = ["Na fila": ["Leituras/2026-12-05.md"], "Todos": ["Leituras/Outra.md"]]

        let afterRename = before.keptPaths(made, movedTo: renamed)
        #expect(afterRename == ["Fila Y": ["Leituras/2026-12-05.md"], "Todos": ["Leituras/Outra.md"]])
        #expect(renamed.keptPaths(afterRename, movedTo: before) == made)
        #expect(before.keptPaths(made, movedTo: before) == made)
    }

    /// Renaming a view to the name another view has doesn't take that view's rows away, nor does undoing it. Rows are
    /// kept by view name, so both views keep both sets of rows.
    @Test func keepsBothViewsRowsWhenARenameTakesAnotherViewsName() throws {
        let before = try BaseFile.parse("views:\n  - type: table\n    name: Na fila\n  - type: table\n    name: Lidos\n")
        let renamed = try BaseFile.parse("views:\n  - type: table\n    name: Lidos\n  - type: table\n    name: Lidos\n")
        let made: [String: Set<String>] = ["Na fila": ["Nova.md"], "Lidos": ["Lida.md"]]

        let afterRename = before.keptPaths(made, movedTo: renamed)
        #expect(afterRename == ["Lidos": ["Nova.md", "Lida.md"]])
        let undone = renamed.keptPaths(afterRename, movedTo: before)
        #expect(undone["Na fila"]?.contains("Nova.md") == true)
        #expect(undone["Lidos"]?.contains("Lida.md") == true)
    }

    /// The search and the limit don't hide a made row either, so the row New row made shows at once.
    @Test func keepsAMadeRowThroughTheSearchAndTheLimit() throws {
        let base = try BaseFile.parse("""
            views:
              - type: table
                name: Tudo
                limit: 2
                order: [file.name]
                sort:
                  - property: file.name
                    direction: ASC
            """)
        let query = BaseQuery(base: base, basePath: "Guias.base", records: vault.records, resolver: vault.resolver)
        #expect(query.table(for: base.views[0]).rows.map(\.item.name) == ["DAS outubro", "DAS setembro"])

        query.keptPaths = ["Tudo": ["Outra.md"]]
        #expect(query.table(for: base.views[0]).rows.map(\.item.name) == ["DAS outubro", "DAS setembro", "Outra"])
        #expect(query.table(for: base.views[0], search: "setembro").rows.map(\.item.name) == ["DAS setembro", "Outra"])
    }

    /// Whether the query has read a note, so the table can tell a row that hasn't loaded yet from one the view hides.
    @Test func knowsWhichNotesItHasRead() throws {
        let query = BaseQuery(base: try BaseFile.parse(""), basePath: "Guias.base", records: vault.records, resolver: vault.resolver)
        #expect(query.hasRecord(atPath: "Outra.md"))
        #expect(!query.hasRecord(atPath: "Nova.md"))
    }

    /// Obsidian's editor indents with tabs, which YAML doesn't allow, so a ```base block reads each tab at the start of
    /// a line as four spaces, as Obsidian does. A `.base` file doesn't.
    @Test func readsTabsInACodeBlockAsSpaces() throws {
        let yaml = "filters:\n\tand:\n\t\t- file.inFolder(\"Empresa\")\r\nviews:\n\t- type: table\n\t  name: Table\n"
        let base = try BaseFile.parse(codeBlock: yaml)
        #expect(base.filters == .and([.expression(#"file.inFolder("Empresa")"#)]))
        #expect(base.views.map(\.name) == ["Table"])
        #expect(throws: BaseError.self) { try BaseFile.parse(yaml) }
        // Only the tabs that indent: one inside a value stays.
        #expect(try BaseFile.parse(codeBlock: "formulas:\n\tsep: \"a\tb\"\n").formulas == ["sep": "a\tb"])
    }

    /// Obsidian shows a base without views, like the empty file it makes for a new base or a ```base block with only
    /// filters, as one table named View.
    @Test func showsABaseWithoutViewsAsObsidiansDefaultTable() throws {
        #expect(try BaseFile.parse("").withDefaultView().views.map(\.name) == ["View"])
        let block = try BaseFile.parse(codeBlock: "filters:\n  and:\n    - file.inFolder(\"Empresa/Guias\")\n").withDefaultView()
        let view = try #require(block.views.first)
        #expect(block.views.count == 1)
        #expect(view.type == "table")
        let query = BaseQuery(base: block, basePath: "Nota.md", records: vault.records, resolver: vault.resolver)
        #expect(query.table(for: view).rows.map(\.item.name) == ["DAS outubro", "DAS setembro"])

        // A base with views keeps them.
        let named = try BaseFile.parse("views:\n  - type: table\n    name: Pagos\n")
        #expect(named.withDefaultView() == named)
    }

    @Test func findsTheViewAnEmbedNames() throws {
        let base = try BaseFile.parse("""
            views:
              - type: table
                name: Pendentes
              - type: table
                name: Pagos
            """)
        #expect(base.viewIndex(named: "Pagos") == 1)
        // Obsidian wants the exact name, and shows an error for one in another case.
        #expect(base.viewIndex(named: "pagos") == nil)
        #expect(base.viewIndex(named: "Pendentes") == 0)
        #expect(base.viewIndex(named: "Todas") == nil)
        #expect(try BaseFile.parse("").viewIndex(named: "Pagos") == nil)
    }

    /// After a reload, the view on screen is found again by its name, at its old place when the view there still has
    /// it, so the second of two views with the same name stays on screen.
    @Test func followsTheViewOnScreenAcrossReloads() throws {
        let base = try BaseFile.parse("""
            views:
              - type: table
                name: Table
              - type: table
                name: Table
              - type: table
                name: Pagos
            """)
        #expect(base.viewIndex(following: "Table", at: 1) == 1)
        #expect(base.viewIndex(following: "Table", at: 0) == 0)
        // The views moved, so the name finds it.
        #expect(base.viewIndex(following: "Pagos", at: 0) == 2)
        #expect(base.viewIndex(following: "Pagos", at: 5) == 2)
        #expect(base.viewIndex(following: "Todas", at: 1) == nil)
    }

    /// The sample vault's note with an embedded view and a code block, as reading view and the editor run them.
    @Test func runsTheSampleVaultsEmbedAndCodeBlock() throws {
        let tree = try VaultScanner.scan(sampleVault)
        let records = tree.allFiles.map(BaseRecord.load)
        let resolver = LinkResolver(tree: tree)
        let note = "Projetos/Painel de leituras.md"

        // `![[Leituras.base#Na fila]]`
        let leituras = try BaseFile.parse(try String(contentsOf: sampleVault.appending(path: "Leituras.base"), encoding: .utf8))
        let view = try #require(leituras.viewIndex(named: "Na fila"))
        let embed = BaseQuery(base: leituras, basePath: "Leituras.base", records: records, resolver: resolver, thisPath: note)
        #expect(embed.table(for: leituras.views[view]).rows.map(\.item.name) == ["Clean Code", "Sapiens"])

        // The ```base block, which picks the books by the note's `autor`.
        let text = try String(contentsOf: sampleVault.appending(path: note), encoding: .utf8)
        let yaml = try #require(ReadingModel.blocks(for: text).lazy.compactMap { block -> String? in
            if case .code("base", let code) = block { code } else { nil }
        }.first)
        let block = try BaseFile.parse(codeBlock: yaml)
        #expect(block.problems.isEmpty)
        let table = BaseQuery(base: block, basePath: note, records: records, resolver: resolver, thisPath: note).table(for: block.views[0])
        #expect(table.rows.map(\.item.name) == ["Duna"])
        #expect(table.rows.first?.cells.last == .string("Painel de leituras.md"))
    }
}
