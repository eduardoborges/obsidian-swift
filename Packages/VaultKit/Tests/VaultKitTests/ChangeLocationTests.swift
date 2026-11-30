import Foundation
import Testing
@testable import VaultKit

/// Undo and Redo stay on the view on screen when it shows the change, and otherwise go to the view that does.
@Suite struct ChangeLocationTests {
    let source = """
        formulas:
          restantes: 'if(lido, 0, paginas)'
          dobro: 'paginas * 2'
          ano: 'inicio.format("YYYY")'
          solta: 'paginas + 1'
        properties:
          formula.restantes:
            displayName: Restantes
        views:
          - type: table
            name: Todos
            order:
              - file.name
              - paginas
              - formula.restantes
          - type: table
            name: Na fila
            order:
              - file.name
              - formula.restantes
              - formula.dobro
            groupBy:
              property: formula.ano
              direction: ASC
        """

    /// Where undoing the change from `before` to `after` shows, and where redoing it does, from view `current`.
    func locations(_ before: String, _ after: String, on current: Int) throws -> [BaseFile.ChangeLocation?] {
        let before = try BaseFile.parse(before), after = try BaseFile.parse(after)
        return [after.location(ofChangeTo: before, preferring: current), before.location(ofChangeTo: after, preferring: current)]
    }

    func at(_ view: Int, _ column: String?, summary: Bool = false) -> BaseFile.ChangeLocation? {
        BaseFile.ChangeLocation(view: view, column: column, isSummary: summary)
    }

    @Test func goesToTheViewWhoseSummaryChanged() throws {
        let changed = try BaseFileWriter.settingSummary("Sum", forColumn: "paginas", inView: 0, of: source)
        #expect(try locations(source, changed, on: 1) == [at(0, "paginas", summary: true), at(0, "paginas", summary: true)])
    }

    @Test func staysOnAViewThatShowsTheChange() throws {
        let removed = try BaseFileWriter.removingFormula("restantes", from: source)
        #expect(try locations(source, removed, on: 1) == [at(1, "formula.restantes"), at(1, "formula.restantes")])
        #expect(try locations(source, removed, on: 0) == [at(0, "formula.restantes"), at(0, "formula.restantes")])
    }

    @Test func goesToTheViewAColumnWasAddedTo() throws {
        let edit = BaseFormulaEdit(key: nil, name: "Metade", expression: "paginas / 2")
        let added = try BaseFileWriter.saving(edit, inView: 1, of: source)
        #expect(try locations(source, added, on: 0) == [at(1, "formula.metade"), at(1, "formula.metade")])
    }

    @Test func goesToTheOnlyViewWithAnEditedFormula() throws {
        let edited = try BaseFileWriter.settingFormula("dobro", to: "paginas * 3", in: source)
        #expect(try locations(source, edited, on: 0) == [at(1, "formula.dobro"), at(1, "formula.dobro")])
    }

    @Test func findsARenamedColumn() throws {
        let renamed = try BaseFileWriter.settingDisplayName("Faltam", forColumn: "formula.restantes", in: source)
        #expect(try locations(source, renamed, on: 1) == [at(1, "formula.restantes"), at(1, "formula.restantes")])
    }

    @Test func goesToTheViewGroupedByAFormula() throws {
        let removed = try BaseFileWriter.removingFormula("ano", from: source)
        #expect(try locations(source, removed, on: 0) == [at(1, nil), at(1, nil)])
        let edited = try BaseFileWriter.settingFormula("ano", to: "inicio.format(\"MM\")", in: source)
        #expect(try locations(source, edited, on: 0) == [at(1, nil), at(1, nil)])
    }

    @Test func findsNothingWhenNoViewShowsTheChange() throws {
        let edited = try BaseFileWriter.settingFormula("solta", to: "paginas + 2", in: source)
        #expect(try locations(source, edited, on: 0) == [nil, nil])
        #expect(try locations(source, source, on: 1) == [nil, nil])
    }
}
