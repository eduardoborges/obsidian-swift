import Foundation
import Testing
@testable import VaultKit

/// The toolbar's search, the Results menu's Copy and Export CSV, and what New puts in a note, over the books in
/// the sample vault: Clean Code, Duna, Neuromancer, O Hobbit and Sapiens.
@Suite struct BaseResultsTests {
    let tree = try! VaultScanner.scan(sampleVault)

    func table(_ view: String = "", search: String = "") throws -> BaseTable {
        let base = try BaseFile.parse("""
            filters: 'file.inFolder("Leituras") && tipo == "livro"'
            views:
              - type: table
                name: T
                order: [file.name, autor, paginas]
                summaries:
                  paginas: Sum
            \(view.split(separator: "\n").map { "    " + $0 }.joined(separator: "\n"))
            """)
        let query = BaseQuery(base: base, basePath: "T.base", records: tree.allFiles.map(BaseRecord.load), resolver: LinkResolver(tree: tree))
        return query.table(for: base.views[0], search: search)
    }

    /// The toolbar words a sort's direction and picks filter operators by the type most notes give a property.
    @Test func infersAPropertysTypeFromTheNotes() throws {
        let base = try BaseFile.parse("views:\n  - type: table\n    name: T\n")
        let query = BaseQuery(base: base, basePath: "T.base", records: tree.allFiles.map(BaseRecord.load), resolver: LinkResolver(tree: tree))
        #expect(query.inferredType(of: "paginas") == .number)
        #expect(query.inferredType(of: "inicio") == .date)
        #expect(query.inferredType(of: "lido") == .checkbox)
        #expect(query.inferredType(of: "autor") == .text)
    }

    // MARK: Search

    @Test func keepsTheRowsWhoseShownValuesMatch() throws {
        #expect(try table(search: "herbert").rows.map(\.item.name) == ["Duna"])
        // Accents and case don't count, and every word has to be in some cell.
        #expect(try table(search: "TOLKIEN hobbit").rows.map(\.item.name) == ["O Hobbit"])
        #expect(try table(search: "tolkien duna").rows.isEmpty)
        #expect(try table(search: "   ").rows.count == 5)
    }

    /// A property the view doesn't show isn't searched.
    @Test func searchesOnlyTheShownColumns() throws {
        #expect(try table(search: "livro").rows.isEmpty)
    }

    /// The name column shows the note's name without `.md`, so `.md` isn't something a row shows.
    @Test func searchesTheNameAsShown() throws {
        #expect(try table(search: ".md").rows.isEmpty)
        #expect(try table(search: "hobbit").rows.map(\.item.name) == ["O Hobbit"])
    }

    /// Dates and numbers match as the table draws them, and as notes write them.
    @Test func searchesDatesAndNumbersAsShown() throws {
        let row = BaseTable.Row(
            item: VaultItem(url: URL(filePath: "/v/Duna.md"), path: "Duna.md", kind: .note),
            cells: [.string("Duna.md"), .date(BaseDates.parse("2026-09-02")!), .number(1500)], readOnlyKeys: []
        )
        let keys = ["file.name", "inicio", "paginas"]
        let english = Locale(identifier: "en_US")
        #expect(row.matches(["Sep", "2026"], keys: keys, locale: english))
        #expect(row.matches(["1,500"], keys: keys, locale: english))
        #expect(row.matches(["set."], keys: keys, locale: Locale(identifier: "pt_BR")))
        #expect(row.matches(["2026-09-02", "1500"], keys: keys, locale: english))
        #expect(!row.matches(["md"], keys: keys, locale: english))
    }

    /// A search that finds nothing leaves the number columns on the right, formulas included. When the filters let
    /// no note in, a property or a formula goes by the type most notes in the vault give it.
    @Test func keepsNumberColumnsAlignedWithoutRows() throws {
        let views = """
            formulas:
              restantes: 'if(lido, 0, paginas)'
              estrelas: 'if(nota, "★".repeat(nota), "")'
            views:
              - type: table
                name: T
                order: [file.name, autor, paginas, formula.restantes, formula.estrelas]
              - type: table
                name: Empty
                filters: 'paginas > 10000'
                order: [file.name, autor, paginas, formula.restantes, formula.estrelas]
            """
        let base = try BaseFile.parse("filters: 'file.inFolder(\"Leituras\") && tipo == \"livro\"'\n" + views)
        let query = BaseQuery(base: base, basePath: "T.base", records: tree.allFiles.map(BaseRecord.load), resolver: LinkResolver(tree: tree))
        #expect(query.table(for: base.views[0]).numericColumns == ["paginas", "formula.restantes"])
        let found = query.table(for: base.views[0], search: "zzz")
        #expect(found.rows.isEmpty)
        #expect(found.numericColumns == ["paginas", "formula.restantes"])
        let filtered = query.table(for: base.views[1])
        #expect(filtered.rows.isEmpty)
        #expect(filtered.numericColumns == ["paginas", "formula.restantes"])
        #expect(filtered.columnTypes["formula.estrelas"] == .text)

        // The base's own filters let no note in either.
        let empty = try BaseFile.parse("filters: 'paginas > 10000'\n" + views)
        let emptyQuery = BaseQuery(base: empty, basePath: "T.base", records: tree.allFiles.map(BaseRecord.load), resolver: LinkResolver(tree: tree))
        let none = emptyQuery.table(for: empty.views[0])
        #expect(none.rows.isEmpty)
        #expect(none.numericColumns == ["paginas", "formula.restantes"])
    }

    /// A search never changes a column's type, so a number column still edits and sorts as numbers when nothing
    /// matches. A column the view gives no value goes by the type it has in the vault.
    @Test func keepsColumnTypesWhateverTheSearchFinds() throws {
        let base = try BaseFile.parse("""
            filters: 'file.inFolder("Leituras") && tipo == "livro"'
            views:
              - type: table
                name: T
                order: [file.name, autor, paginas, lido, inicio, file.size]
              - type: table
                name: Empty
                filters: 'paginas > 10000'
                order: [file.name, autor, paginas, lido, inicio, file.size]
            """)
        let query = BaseQuery(base: base, basePath: "T.base", records: tree.allFiles.map(BaseRecord.load), resolver: LinkResolver(tree: tree))
        let expected: [String: PropertyType] = [
            "file.name": .text, "autor": .text, "paginas": .number, "lido": .checkbox, "inicio": .date, "file.size": .number,
        ]
        #expect(query.table(for: base.views[0]).columnTypes == expected)
        let found = query.table(for: base.views[0], search: "zzz")
        #expect(found.rows.isEmpty)
        #expect(found.columnTypes == expected)
        let filtered = query.table(for: base.views[1])
        #expect(filtered.rows.isEmpty)
        #expect(filtered.columnTypes == expected)
    }

    @Test func totalsOnlyTheRowsFound() throws {
        let found = try table(search: "herbert")
        #expect(found.summaries[2]?.value == .number(680))
        let grouped = try table("groupBy:\n  property: lido", search: "a")
        #expect(grouped.groups?.flatMap(\.rows).map(\.item.name) == grouped.rows.map(\.item.name))
    }

    // MARK: Copy and export

    let sample = BaseTable(
        columns: [.init(key: "file.name", title: "Name"), .init(key: "autor", title: "Autor"), .init(key: "obs", title: "Obs")],
        rows: [
            .init(item: VaultItem(url: URL(filePath: "/v/Duna.md"), path: "Duna.md", kind: .note), cells: [.string("Duna"), .string("Frank Herbert"), .string("a, \"b\" | c")], readOnlyKeys: []),
            .init(item: VaultItem(url: URL(filePath: "/v/Sapiens.md"), path: "Sapiens.md", kind: .note), cells: [.string("Sapiens"), .list([.string("Yuval"), .number(2)]), .string("linha 1\nlinha 2\tfim")], readOnlyKeys: []),
        ],
        groups: nil, summaries: [nil, nil, nil], problems: []
    )

    @Test func copiesTabSeparatedValues() {
        #expect(sample.tabSeparated == "Name\tAutor\tObs\nDuna\tFrank Herbert\ta, \"b\" | c\nSapiens\tYuval, 2\tlinha 1 linha 2 fim\n")
    }

    @Test func copiesAMarkdownTable() {
        #expect(sample.markdownTable == """
            | Name | Autor | Obs |
            | --- | --- | --- |
            | Duna | Frank Herbert | a, "b" \\| c |
            | Sapiens | Yuval, 2 | linha 1 linha 2\tfim |

            """)
    }

    @Test func exportsCSV() {
        #expect(sample.csv == "Name,Autor,Obs\nDuna,Frank Herbert,\"a, \"\"b\"\" | c\"\nSapiens,\"Yuval, 2\",\"linha 1\nlinha 2\tfim\"\n")
    }

    @Test func exportsTheViewAsShown() throws {
        let text = try table("sort:\n  - property: paginas\n    direction: DESC\nlimit: 2").csv
        #expect(text == "Name,autor,paginas\nDuna,Frank Herbert,680\nSapiens,Yuval Noah Harari,464\n")
    }

    // MARK: New

    @Test func fillsTheFolderAndPropertiesTheFiltersAskFor() throws {
        let base = try BaseFile.parse("""
            filters:
              and:
                - file.inFolder("🏠 Pessoal/Tarefas/")
                - or:
                    - prioridade == "alta"
                    - prioridade == "média"
            views:
              - type: table
                name: Abertas
                filters:
                  and:
                    - status == 'todo'
                    - pontos == 3
                    - feito == false
                    - prazo == date("2026-12-01")
                    - status == "outro"
                    - formula.atraso == 1
                    - file.name == "X"
                    - not:
                        - arquivada == true
              - type: table
                name: Todas
            """)
        let note = base.newNote(forView: 0)
        #expect(note.folder == "🏠 Pessoal/Tarefas")
        #expect(note.properties.map(\.key) == ["status", "pontos", "feito", "prazo"])
        #expect(note.properties.map(\.value).prefix(3) == [.string("todo"), .number(3), .bool(false)])
        if case .date = note.properties[3].value {} else { Issue.record("prazo isn't a date") }
        #expect(base.newNote(forView: 1) == BaseNewNote(folder: "🏠 Pessoal/Tarefas", properties: []))
    }

    @Test func namesANewRowAfterTheLocalDay() throws {
        let saoPaulo = try #require(TimeZone(identifier: "America/Sao_Paulo"))
        // 23:30 in São Paulo is already the next day in UTC.
        let lateEvening = try Date("2026-12-04T23:30:00-03:00", strategy: .iso8601)
        #expect(BaseNewNote.rowName(for: lateEvening, timeZone: saoPaulo) == "2026-12-04")
        #expect(BaseNewNote.rowName(for: lateEvening, timeZone: .gmt) == "2026-12-05")
    }

    /// Whether the note New makes for view `index` shows in that view.
    func newNoteShows(in base: BaseFile, view index: Int = 0) -> Bool {
        let template = base.newNote(forView: index)
        let text = template.properties.reduce("") { PropertyWriter.setting($1.key, to: $1.value, in: $0) }
        let path = (template.folder.map { $0 + "/" } ?? "") + "Untitled.md"
        let record = BaseRecord(item: VaultItem(url: URL(filePath: "/v/" + path), path: path, kind: .note), text: text, size: 0, created: nil, modified: nil)
        let query = BaseQuery(base: base, basePath: "T.base", records: [record], resolver: LinkResolver(tree: tree))
        return query.table(for: base.views[index]).rows.count == 1
    }

    /// A view that narrows the base's folder to a subfolder gets its note in the subfolder.
    @Test func takesTheFolderEveryFolderFilterAccepts() throws {
        let base = try BaseFile.parse("""
            filters:
              and:
                - file.inFolder("Projects")
                - status == "todo"
            views:
              - type: table
                name: Active
                filters:
                  and:
                    - file.inFolder("Projects/Active")
                    - prio == 2
              - type: table
                name: Exact
                filters: 'file.folder == "Projects"'
            """)
        #expect(base.newNote(forView: 0).folder == "Projects/Active")
        #expect(newNoteShows(in: base, view: 0))
        #expect(base.newNote(forView: 1).folder == "Projects")
        #expect(newNoteShows(in: base, view: 1))
    }

    /// One filter that joins its conditions with `&&` asks for each of them, as an `and` list does.
    @Test func readsConditionsJoinedWithAnd() throws {
        let base = try BaseFile.parse("""
            filters: 'file.inFolder("Leituras") && tipo == "livro" && lido == false'
            views:
              - type: table
            """)
        #expect(base.newNote(forView: 0).folder == "Leituras")
        #expect(base.newNote(forView: 0).properties.map(\.key) == ["tipo", "lido"])
        #expect(newNoteShows(in: base))
    }

    /// Obsidian's New adds the properties `file.hasProperty` filters ask for, empty unless an equality sets them.
    @Test func addsThePropertiesAHasPropertyFilterAsksFor() throws {
        let base = try BaseFile.parse("""
            filters:
              and:
                - file.hasProperty("due")
                - file.hasProperty("status")
                - status == "todo"
            views:
              - type: table
            """)
        let note = base.newNote(forView: 0)
        #expect(note.properties.map(\.key) == ["status", "due"])
        #expect(note.properties.map(\.value) == [.string("todo"), .null])
        #expect(newNoteShows(in: base))
    }

    /// A folder that climbs out of the vault isn't one New can use.
    @Test func ignoresAFolderOutsideTheVault() throws {
        let base = try BaseFile.parse("filters: 'file.inFolder(\"../../etc\")'\nviews:\n  - type: table\n")
        #expect(base.newNote(forView: 0).folder == nil)
    }

    @Test func takesTheFolderFromAFolderEquality() throws {
        let base = try BaseFile.parse("filters: 'file.folder == \"Leituras\"'\nviews:\n  - type: table\n")
        #expect(base.newNote(forView: 0).folder == "Leituras")
        #expect(try BaseFile.parse("views:\n  - type: table\n").newNote(forView: 0) == BaseNewNote(folder: nil, properties: []))
    }
}
