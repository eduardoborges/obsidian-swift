import Foundation
import Testing
import Yams
@testable import VaultKit

/// The toolbar's changes to a base, each written line by line. The base is laid out like the examples in
/// Obsidian's help (Bases › Bases syntax), with comments that have to stay.
@Suite struct BaseToolbarWriterTests {
    let source = """
        # Tarefas da casa
        filters:
          and:
            - file.inFolder("Tarefas")
        properties:
          status:
            displayName: Status
        views:
          - type: table
            name: Abertas # as que faltam
            order:
              - file.name
              - status
              - prazo
            sort:
              - property: prazo
                direction: ASC
          # Quadro por status
          - type: kanban
            name: "Quadro"
            groupBy:
              property: status
              direction: ASC
            groupOrder:
              - Planned
              - In progress
              - Done

        """

    /// The text with `old` replaced by `new`, which has to be there exactly once.
    func replacing(_ old: String, with new: String, in text: String? = nil) -> String {
        let text = text ?? source
        #expect(text.components(separatedBy: old).count == 2, "\(old) isn't there once")
        return text.replacingOccurrences(of: old, with: new)
    }

    // MARK: Views

    @Test func addsAView() throws {
        #expect(try BaseFileWriter.addingView(type: "cards", name: "Cards", to: source)
            == source + "  - type: cards\n    name: Cards\n")
    }

    @Test func addsTheFirstView() throws {
        #expect(try BaseFileWriter.addingView(type: "table", name: "Table", to: "") == "views:\n  - type: table\n    name: Table\n")
        let filtersOnly = "# Só filtros\nfilters: 'tipo == \"livro\"'\n"
        #expect(try BaseFileWriter.addingView(type: "table", name: "Table", to: filtersOnly)
            == filtersOnly + "views:\n  - type: table\n    name: Table\n")
        #expect(try BaseFileWriter.addingView(type: "list", name: "Lista", to: "views: []\n") == "views:\n  - type: list\n    name: Lista\n")
    }

    /// An embed shows a base without views as a table named View, so its first change writes that view.
    @Test func writesTheDefaultViewOfABaseWithoutViews() throws {
        #expect(try BaseFileWriter.addingDefaultView(to: "") == "views:\n  - type: table\n    name: View\n")
        let filtersOnly = "# Só filtros\nfilters: 'tipo == \"livro\"'\n"
        let written = try BaseFileWriter.addingDefaultView(to: filtersOnly)
        #expect(written == filtersOnly + "views:\n  - type: table\n    name: View\n")
        #expect(try BaseFile.parse(written).views.map(\.name) == BaseFile.parse(filtersOnly).withDefaultView().views.map(\.name))
        #expect(try BaseFileWriter.addingSort("autor", ascending: true, toView: 0, of: written).contains("property: autor"))
        #expect(try BaseFileWriter.addingDefaultView(to: source) == source)
    }

    /// The copy's lines are the view's own, comments and all, under its new name.
    @Test func duplicatesAView() throws {
        let duplicated = try BaseFileWriter.duplicatingView(0, as: "Abertas 2", in: source)
        let copy = """
              - type: table
                name: Abertas 2 # as que faltam
                order:
                  - file.name
                  - status
                  - prazo
                sort:
                  - property: prazo
                    direction: ASC

            """
        #expect(duplicated == replacing("  # Quadro por status\n", with: copy + "  # Quadro por status\n"))
        #expect(try BaseFile.parse(duplicated).views.map(\.name) == ["Abertas", "Abertas 2", "Quadro"])
    }

    @Test func duplicatesAViewWithoutAName() throws {
        let base = "views:\n  - type: table\n    order: [a, b]\n"
        #expect(try BaseFileWriter.duplicatingView(0, as: "Table 2", in: base)
            == base + "  - type: table\n    order: [a, b]\n    name: Table 2\n")
    }

    @Test func renamesAViewInItsOwnQuotes() throws {
        #expect(try BaseFileWriter.renamingView(0, to: "Pendentes", in: source)
            == replacing("name: Abertas # as que faltam", with: "name: Pendentes # as que faltam"))
        #expect(try BaseFileWriter.renamingView(1, to: "Board: status", in: source)
            == replacing("name: \"Quadro\"", with: "name: \"Board: status\""))
    }

    @Test func changesAViewsType() throws {
        #expect(try BaseFileWriter.settingType("cards", ofView: 1, in: source) == replacing("  - type: kanban", with: "  - type: cards"))
    }

    @Test func removesAView() throws {
        let first = try BaseFileWriter.removingView(0, from: source)
        #expect(first == replacing(
            "  - type: table\n    name: Abertas # as que faltam\n    order:\n      - file.name\n      - status\n      - prazo\n    sort:\n      - property: prazo\n        direction: ASC\n",
            with: ""
        ))
        #expect(try BaseFile.parse(first).views.map(\.name) == ["Quadro"])
        let last = try BaseFileWriter.removingView(1, from: source)
        #expect(try BaseFile.parse(last).views.map(\.name) == ["Abertas"])
        #expect(last.hasSuffix("        direction: ASC\n  # Quadro por status\n"))
    }

    /// A view moves with the comment above it, also from the last line of a file without a line break.
    @Test func movesAView() throws {
        let kanban = "  # Quadro por status\n  - type: kanban\n    name: \"Quadro\"\n    groupBy:\n      property: status\n      direction: ASC\n    groupOrder:\n      - Planned\n      - In progress\n      - Done\n"
        let up = try BaseFileWriter.movingView(1, to: 0, in: source)
        #expect(up == replacing("views:\n", with: "views:\n" + kanban, in: source.replacingOccurrences(of: kanban, with: "")))
        #expect(try BaseFileWriter.movingView(0, to: 1, in: up) == source)

        let unterminated = String(source.dropLast())
        let moved = try BaseFileWriter.movingView(1, to: 0, in: unterminated)
        #expect(moved == String(up.dropLast()))
        #expect(try BaseFileWriter.movingView(0, to: 1, in: moved) == unterminated)
    }

    @Test func movesAViewInAFileWithCRLF() throws {
        let crlf = source.replacingOccurrences(of: "\n", with: "\r\n")
        let moved = try BaseFileWriter.movingView(1, to: 0, in: crlf)
        #expect(moved == (try BaseFileWriter.movingView(1, to: 0, in: source)).replacingOccurrences(of: "\n", with: "\r\n"))
    }

    // MARK: Sort

    @Test func addsASortProperty() throws {
        let added = try BaseFileWriter.addingSort("prazo", ascending: false, toView: 1, of: source)
        #expect(added == source + "    sort:\n      - property: prazo\n        direction: DESC\n")
        #expect(try BaseFile.parse(added).views[1].sort == [.init(property: "prazo", ascending: false)])

        let second = try BaseFileWriter.addingSort("formula.atraso", ascending: true, toView: 0, of: source)
        #expect(second == replacing(
            "        direction: ASC\n  # Quadro",
            with: "        direction: ASC\n      - property: formula.atraso\n        direction: ASC\n  # Quadro"
        ))
    }

    @Test func changesASortProperty() throws {
        #expect(try BaseFileWriter.settingSortDirection(ascending: false, at: 0, inView: 0, of: source)
            == replacing("        direction: ASC\n  # Quadro", with: "        direction: DESC\n  # Quadro"))
        #expect(try BaseFileWriter.settingSortProperty("status", at: 0, inView: 0, of: source)
            == replacing("      - property: prazo", with: "      - property: status"))
    }

    /// A sort item without a property isn't in the Sort popover, so the rows after it still act on their own items.
    @Test func skipsSortItemsWithoutAProperty() throws {
        let text = """
            views:
              - type: table
                name: T
                sort:
                  - property: a
                  - direction: DESC
                  - property: b
                    direction: DESC
            """
        #expect(try BaseFile.parse(text).views[0].sort.map(\.property) == ["a", "b"])
        let removed = try BaseFileWriter.removingSort(at: 1, inView: 0, of: text)
        #expect(removed == text.replacingOccurrences(of: "\n      - property: b\n        direction: DESC", with: ""))
        let turned = try BaseFileWriter.settingSortDirection(ascending: true, at: 1, inView: 0, of: text)
        #expect(try BaseFile.parse(turned).views[0].sort.map(\.ascending) == [true, true])
        let moved = try BaseFileWriter.movingSort(from: 1, to: 0, inView: 0, of: text)
        #expect(try BaseFile.parse(moved).views[0].sort.map(\.property) == ["b", "a"])
        #expect(throws: BaseError.self) { try BaseFileWriter.removingSort(at: 2, inView: 0, of: text) }
    }

    @Test func removesASortProperty() throws {
        #expect(try BaseFileWriter.removingSort(at: 0, inView: 0, of: source)
            == replacing("    sort:\n      - property: prazo\n        direction: ASC\n", with: ""))
        let two = try BaseFileWriter.addingSort("status", ascending: true, toView: 0, of: source)
        #expect(try BaseFileWriter.removingSort(at: 1, inView: 0, of: two) == source)
        #expect(try BaseFileWriter.removingSort(at: 0, inView: 0, of: two)
            == replacing("      - property: prazo\n        direction: ASC\n", with: "", in: two))
    }

    @Test func movesASortProperty() throws {
        let two = try BaseFileWriter.addingSort("status", ascending: false, toView: 0, of: source)
        let moved = try BaseFileWriter.movingSort(from: 1, to: 0, inView: 0, of: two)
        #expect(moved == replacing(
            "      - property: prazo\n        direction: ASC\n      - property: status\n        direction: DESC\n",
            with: "      - property: status\n        direction: DESC\n      - property: prazo\n        direction: ASC\n",
            in: two
        ))
        #expect(try BaseFile.parse(moved).views[0].sort.map(\.property) == ["status", "prazo"])
    }

    /// Obsidian's own sort is a flow mapping in some hand-written bases, which the writer reads back the same.
    @Test func changesASortWrittenInFlowStyle() throws {
        let base = "views:\n  - type: table\n    sort:\n      - {property: nota, direction: ASC}\n"
        let changed = try BaseFileWriter.settingSortDirection(ascending: false, at: 0, inView: 0, of: base)
        #expect(try BaseFile.parse(changed).views[0].sort == [.init(property: "nota", ascending: false)])
    }

    // MARK: Groups

    @Test func groupsAView() throws {
        let grouped = try BaseFileWriter.settingGroupBy("status", ascending: false, inView: 0, of: source)
        #expect(grouped == replacing(
            "    name: Abertas # as que faltam\n",
            with: "    name: Abertas # as que faltam\n    groupBy:\n      property: status\n      direction: DESC\n"
        ))
        #expect(try BaseFile.parse(grouped).views[0].groupBy == .init(property: "status", ascending: false))
    }

    @Test func changesTheGroupDirectionAlone() throws {
        #expect(try BaseFileWriter.settingGroupBy("status", ascending: false, inView: 1, of: source)
            == replacing("      direction: ASC\n    groupOrder", with: "      direction: DESC\n    groupOrder"))
        #expect(try BaseFileWriter.settingGroupBy("note.status", ascending: true, inView: 1, of: source) == source)
    }

    /// The old property's values don't name the new one's groups, so `groupOrder` goes.
    @Test func groupsByAnotherProperty() throws {
        #expect(try BaseFileWriter.settingGroupBy("prazo", ascending: true, inView: 1, of: source)
            == replacing("      property: status\n      direction: ASC\n    groupOrder:\n      - Planned\n      - In progress\n      - Done\n",
                         with: "      property: prazo\n      direction: ASC\n"))
    }

    @Test func stopsGrouping() throws {
        #expect(try BaseFileWriter.settingGroupBy(nil, inView: 1, of: source)
            == replacing("    groupBy:\n      property: status\n      direction: ASC\n    groupOrder:\n      - Planned\n      - In progress\n      - Done\n", with: ""))
    }

    @Test func ordersGroupsByHand() throws {
        let grouped = try BaseFileWriter.settingGroupBy("nota", inView: 0, of: source)
        let manual = try BaseFileWriter.settingGroupOrder([.number(5), .string("a: b"), .null, .bool(true)], inView: 0, of: grouped)
        #expect(manual == replacing(
            "      direction: ASC\n    order:",
            with: "      direction: ASC\n    groupOrder:\n      - 5\n      - 'a: b'\n      - null\n      - true\n    order:",
            in: grouped
        ))
        #expect(try BaseFile.parse(manual).views[0].groupOrder == [.number(5), .string("a: b"), .null, .bool(true)])
        #expect(try BaseFileWriter.settingGroupOrder(nil, inView: 0, of: manual) == grouped)
    }

    /// A link goes in as `[[target]]`, as Obsidian writes it, so it reads back as the same link.
    @Test func writesALinkGroupAsALink() throws {
        let grouped = try BaseFileWriter.settingGroupBy("status", inView: 0, of: source)
        let link = BaseValue.link(BaseLink(target: "Done", display: .text("Pronto")))
        let manual = try BaseFileWriter.settingGroupOrder([link, .null], inView: 0, of: grouped)
        #expect(manual.contains("    groupOrder:\n      - '[[Done|Pronto]]'\n      - null\n"))
        #expect(try BaseFile.parse(manual).views[0].groupOrder == [link, .null])
        let added = try BaseFileWriter.addingGroup(.link(BaseLink(target: "Todo")), inView: 1, of: source)
        #expect(added == source + "      - '[[Todo]]'\n")
    }

    @Test func showsHidesAndMovesGroups() throws {
        let added = try BaseFileWriter.addingGroup(.string("Blocked"), inView: 1, of: source)
        #expect(added == source + "      - Blocked\n")
        let hidden = try BaseFileWriter.removingGroup(at: 1, inView: 1, of: source)
        #expect(hidden == replacing("      - In progress\n", with: ""))
        let moved = try BaseFileWriter.movingGroup(from: 2, to: 0, inView: 1, of: source)
        #expect(moved == replacing("      - Planned\n      - In progress\n      - Done\n", with: "      - Done\n      - Planned\n      - In progress\n"))

        // Hiding every group leaves an empty list, which hides them all, instead of showing them all again.
        var text = source
        for _ in 0..<3 { text = try BaseFileWriter.removingGroup(at: 0, inView: 1, of: text) }
        #expect(text == replacing("    groupOrder:\n      - Planned\n      - In progress\n      - Done\n", with: "    groupOrder: []\n"))
        #expect(try BaseFile.parse(text).views[1].groupOrder == [])
        #expect(try BaseFileWriter.addingGroup(.null, inView: 1, of: text)
            == replacing("    groupOrder:\n      - Planned\n      - In progress\n      - Done\n", with: "    groupOrder:\n      - null\n"))
    }

    // MARK: Columns

    @Test func hidesAndMovesColumns() throws {
        #expect(try BaseFileWriter.removingColumn("note.status", fromView: 0, of: source) == replacing("      - status\n", with: ""))
        #expect(try BaseFileWriter.movingColumn(from: 2, to: 0, inView: 0, of: source)
            == replacing("      - file.name\n      - status\n      - prazo\n", with: "      - prazo\n      - file.name\n      - status\n"))

        let flow = "views:\n  - type: table\n    order: [file.name, note.autor, 'a, b'] # colunas\n"
        #expect(try BaseFileWriter.movingColumn(from: 2, to: 0, inView: 0, of: flow)
            == "views:\n  - type: table\n    order: ['a, b', file.name, note.autor] # colunas\n")
        #expect(try BaseFileWriter.removingColumn("autor", fromView: 0, of: flow)
            == "views:\n  - type: table\n    order: [file.name, 'a, b'] # colunas\n")
    }

    @Test func hidingTheLastColumnShowsTheNameColumn() throws {
        let base = "views:\n  - type: table\n    order:\n      - autor\n    limit: 5\n"
        let hidden = try BaseFileWriter.removingColumn("autor", fromView: 0, of: base)
        #expect(hidden == "views:\n  - type: table\n    limit: 5\n")
        #expect(try BaseFile.parse(hidden).views[0].order == [])
    }

    // MARK: Limit

    @Test func setsTheLimit() throws {
        let limited = try BaseFileWriter.settingLimit(10, inView: 0, of: source)
        #expect(limited == replacing("        direction: ASC\n  # Quadro", with: "        direction: ASC\n    limit: 10\n  # Quadro"))
        #expect(try BaseFile.parse(limited).views[0].limit == 10)
        #expect(try BaseFileWriter.settingLimit(25, inView: 0, of: limited) == replacing("    limit: 10\n", with: "    limit: 25\n", in: limited))
        #expect(try BaseFileWriter.settingLimit(nil, inView: 0, of: limited) == source)
        #expect(throws: BaseError.self) { try BaseFileWriter.settingLimit(0, inView: 0, of: source) }
    }

    // MARK: Generic edits

    @Test func refusesViewsThatArentThere() {
        #expect(throws: BaseError.self) { try BaseFileWriter.renamingView(2, to: "X", in: source) }
        #expect(throws: BaseError.self) { try BaseFileWriter.movingView(0, to: 5, in: source) }
        #expect(throws: BaseError.self) { try BaseFileWriter.removingSort(at: 1, inView: 0, of: source) }
    }

    /// Each change is made by the line editor, never by writing the whole file again.
    @Test func neverWritesTheFileAgain() throws {
        _ = try edited(source) { root throws(BaseError) in SetChange(["views", 1, "name"], to: .text("Kanban"), in: root) }
        _ = try edited(source) { _ throws(BaseError) in MoveItemChange(path: ["views"], source: 0, destination: 1) }
        _ = try edited(source) { _ throws(BaseError) in RemoveKeyChange(path: ["views", 1, "groupOrder"]) }
        _ = try edited(source) { _ throws(BaseError) in InsertItemChange(path: ["views", 0, "sort"], index: 0, value: .mapping([("property", .text("a"))])) }
        _ = try edited(source) { _ throws(BaseError) in try RenameKeyChange(["filters", "and"], to: "or") }
        _ = try edited(source) { _ throws(BaseError) in try DuplicateViewChange(1, named: "Quadro 2") }
    }

    @Test func insertsAnItemBeforeTheCommentAboveTheNext() throws {
        let base = "views:\n  - type: table\n    sort:\n      # primeiro o prazo\n      - property: prazo\n"
        let inserted = try edited(base) { _ throws(BaseError) in
            InsertItemChange(path: ["views", 0, "sort"], index: 0, value: .mapping([("property", .text("status")), ("direction", .text("ASC"))]))
        }
        #expect(inserted == "views:\n  - type: table\n    sort:\n      - property: status\n        direction: ASC\n      # primeiro o prazo\n      - property: prazo\n")
    }

    @Test func renamesAFilterGroup() throws {
        let renamed = try edited(source) { _ throws(BaseError) in try RenameKeyChange(["filters", "and"], to: "or") }
        #expect(renamed == replacing("  and:\n    - file.inFolder", with: "  or:\n    - file.inFolder"))
        #expect(try BaseFile.parse(renamed).filters == .or([.expression("file.inFolder(\"Tarefas\")")]))
    }

    /// New lines follow the file's own indent: here four spaces, with list dashes at their key's column.
    @Test func writesNewBlocksInTheFilesIndent() throws {
        let base = "properties:\n    autor:\n        displayName: Autor\nviews:\n- type: table\n  name: T\n  order:\n  - a\n"
        let grouped = try edited(base) { root throws(BaseError) in
            SetChange(["views", 0, "groupBy"], to: .mapping([("property", .text("a")), ("direction", .text("ASC"))]), in: root)
        }
        #expect(grouped == replacing("  name: T\n", with: "  name: T\n  groupBy:\n      property: a\n      direction: ASC\n", in: base))
        let sorted = try edited(base) { _ throws(BaseError) in
            InsertItemChange(path: ["views", 0, "sort"], index: nil, value: .mapping([("property", .text("a")), ("direction", .text("DESC"))]))
        }
        #expect(sorted == base + "  sort:\n  - property: a\n    direction: DESC\n")
    }
}
