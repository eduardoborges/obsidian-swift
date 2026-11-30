import Foundation
import Testing
@testable import VaultKit

/// How the keyboard moves through a base's table, as Obsidian's table moves.
@Suite struct BaseCellSelectionTests {
    typealias Position = BaseCellSelection.Position

    /// Three groups of 3, 0 (folded) and 2 rows, with 4 columns.
    let shape = BaseTableShape(rowCounts: [3, 0, 2], columnCount: 4)

    func at(_ group: Int, _ row: Int, _ column: Int) -> BaseCellSelection {
        BaseCellSelection(Position(group: group, row: row, column: column))
    }

    @Test func startsOnTheFirstCellOfTheFirstGroupWithRows() {
        #expect(BaseCellSelection.first(in: BaseTableShape(rowCounts: [0, 2], columnCount: 3)) == at(1, 0, 0))
        #expect(BaseCellSelection.first(in: BaseTableShape(rowCounts: [0], columnCount: 3)) == nil)
        #expect(BaseCellSelection.first(in: BaseTableShape(rowCounts: [2], columnCount: 0)) == nil)
    }

    @Test func arrowsStopAtTheEdges() {
        #expect(at(0, 0, 0).moving(.left, in: shape) == at(0, 0, 0))
        #expect(at(0, 0, 0).moving(.up, in: shape) == at(0, 0, 0))
        #expect(at(0, 1, 3).moving(.right, in: shape) == at(0, 1, 3))
        #expect(at(0, 1, 1).moving(.right, in: shape) == at(0, 1, 2))
    }

    @Test func upAndDownGoOnToTheNextGroupThatShowsRows() {
        #expect(at(0, 2, 1).moving(.down, in: shape) == at(2, 0, 1))
        #expect(at(2, 0, 1).moving(.up, in: shape) == at(0, 2, 1))
        #expect(at(2, 1, 1).moving(.down, in: shape) == at(2, 1, 1))
        #expect(at(0, 0, 2).moving(.pageDown(4), in: shape) == at(2, 1, 2))
        #expect(at(2, 1, 0).moving(.pageUp(10), in: shape) == at(0, 0, 0))
    }

    @Test func homeEndAndCommandArrowsGoToTheEnds() {
        #expect(at(0, 1, 2).moving(.firstColumn, in: shape) == at(0, 1, 0))
        #expect(at(0, 1, 2).moving(.lastColumn, in: shape) == at(0, 1, 3))
        #expect(at(0, 1, 2).moving(.firstRow, in: shape) == at(0, 0, 2))
        #expect(at(0, 1, 2).moving(.lastRow, in: shape) == at(0, 2, 2))
    }

    @Test func tabWrapsToTheNextRowAndGroup() {
        #expect(at(0, 0, 2).moving(.next, in: shape) == at(0, 0, 3))
        #expect(at(0, 0, 3).moving(.next, in: shape) == at(0, 1, 0))
        #expect(at(0, 2, 3).moving(.next, in: shape) == at(2, 0, 0))
        #expect(at(2, 1, 3).moving(.next, in: shape) == at(2, 1, 3))
        #expect(at(2, 0, 0).moving(.previous, in: shape) == at(0, 2, 3))
        #expect(at(0, 1, 0).moving(.previous, in: shape) == at(0, 0, 3))
        // Shift-Tab is a move back, not a selection.
        #expect(at(0, 1, 1).moving(.previous, extending: true, in: shape) == at(0, 1, 0))
    }

    @Test func shiftArrowsGrowAndShrinkTheSelection() {
        let grown = at(0, 0, 1).moving(.down, extending: true, in: shape).moving(.right, extending: true, in: shape)
        #expect(grown.active == Position(row: 1, column: 2))
        #expect(grown.rows == 0...1)
        #expect(grown.columns == 1...2)
        #expect(grown.contains(Position(row: 0, column: 2)))
        #expect(!grown.contains(Position(group: 2, row: 0, column: 2)))

        let back = grown.moving(.up, extending: true, in: shape)
        #expect(back.rows == 0...0)
        #expect(back.columns == 1...2)
        #expect(back.moving(.left, extending: true, in: shape) == at(0, 0, 1))
    }

    @Test func aSelectionStaysInItsGroup() {
        let selection = at(0, 1, 0).moving(.pageDown(5), extending: true, in: shape)
        #expect(selection.active == Position(row: 2, column: 0))
        #expect(selection.rows == 1...2)
    }

    @Test func aPlainMoveSelectsOnlyTheCellItLandsOn() {
        let selection = at(0, 0, 0).moving(.down, extending: true, in: shape).moving(.right, in: shape)
        #expect(selection == at(0, 1, 1))
        #expect(selection.isSingleCell)
    }

    @Test func shiftClickSelectsAsFarAsTheCell() {
        let selection = at(0, 2, 3).extending(to: Position(row: 0, column: 1))
        #expect(selection.rows == 0...2)
        #expect(selection.columns == 1...3)
        #expect(selection.active == Position(row: 0, column: 1))
        // A cell in another group starts over there.
        #expect(selection.extending(to: Position(group: 2, row: 1, column: 0)) == at(2, 1, 0))
    }

    @Test func selectsTheGroupAColumnOrARow() {
        let all = at(2, 1, 2).selectingGroup(in: shape)
        #expect(all.rows == 0...1)
        #expect(all.columns == 0...3)
        #expect(all.active == Position(group: 2, row: 1, column: 2))
        #expect(at(0, 1, 2).selectingColumns(in: shape).rows == 0...2)
        #expect(at(0, 1, 2).selectingColumns(in: shape).columns == 2...2)
        #expect(at(0, 1, 2).selectingRows(in: shape).columns == 0...3)
        #expect(all.collapsed == at(2, 1, 2))
    }

    @Test func staysInPlaceWhenTheTableChanges() {
        let selection = at(0, 1, 1).moving(.down, extending: true, in: shape).moving(.right, extending: true, in: shape)
        // A row went away.
        let fewer = selection.fitted(to: BaseTableShape(rowCounts: [2, 0, 2], columnCount: 4))
        #expect(fewer?.active == Position(row: 1, column: 2))
        #expect(fewer?.rows == 1...1)
        // A column went away.
        #expect(at(0, 0, 3).fitted(to: BaseTableShape(rowCounts: [3], columnCount: 2)) == at(0, 0, 1))
        // Its group was folded, so the next one with rows takes the keyboard.
        #expect(at(0, 2, 1).fitted(to: BaseTableShape(rowCounts: [0, 0, 2], columnCount: 4)) == at(2, 1, 1))
        #expect(at(2, 0, 0).fitted(to: BaseTableShape(rowCounts: [1], columnCount: 4)) == at(0, 0, 0))
        #expect(at(0, 0, 0).fitted(to: BaseTableShape(rowCounts: [0], columnCount: 4)) == nil)
    }

    @Test func readsTheShapeOfATable() {
        let row = BaseTable.Row(item: VaultItem(url: URL(filePath: "/v/A.md"), path: "A.md", kind: .note), cells: [.null], readOnlyKeys: [])
        let groups = [
            BaseTable.Group(value: .string("a"), rows: [row, row], summaries: [nil]),
            BaseTable.Group(value: .null, rows: [row], summaries: [nil]),
        ]
        let table = BaseTable(
            columns: [.init(key: "x", title: "x")], rows: [row, row, row], groups: groups, summaries: [nil], problems: []
        )
        #expect(BaseTableShape(table, folded: [""]) == BaseTableShape(rowCounts: [2, 0], columnCount: 1))
    }
}
