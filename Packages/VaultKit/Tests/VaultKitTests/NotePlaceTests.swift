import Foundation
import Testing
@testable import VaultKit

@Suite struct NotePlaceTests {
    private typealias Position = NotePlace.Position
    private typealias Start = LinePositions.Start

    private let note = "---\ntags: [a]\n---\n# Café\n\nPrimeira linha\r\nSegunda 😀 linha\n" as NSString

    @Test func aPositionIsALineAndAColumn() {
        let segunda = note.range(of: "Segunda").location
        #expect(Position(location: segunda, in: note) == Position(line: 6, column: 0))
        // Columns count UTF-16 units, as Obsidian's editor does, so the emoji takes two.
        let after = NSMaxRange(note.range(of: "😀"))
        #expect(Position(location: after, in: note) == Position(line: 6, column: 10))
        #expect(Position(line: 6, column: 10).location(in: note) == after)
        // A CRLF ends the line before.
        #expect(Position(location: segunda - 1, in: note).line == 5)
        #expect(Position(location: note.length, in: note) == Position(line: 7, column: 0))
    }

    /// The note can change on disk between leaving it and coming back.
    @Test func aPositionStaysInsideTheTextAsItIsNow() {
        let short = "# Café\nab\n" as NSString
        #expect(Position(line: 1, column: 40).location(in: short) == 9)
        #expect(Position(line: 9, column: 3).location(in: short) == short.length)
    }

    @Test func aSelectionGoesBackToTheSameRange() {
        let range = note.range(of: "Primeira linha\r\nSegunda")
        let selection = NotePlace.Selection(range, in: note)
        #expect(selection.from == Position(line: 5, column: 0))
        #expect(selection.to == Position(line: 6, column: 7))
        #expect(selection.range(in: note) == range)
        let caret = NotePlace.Selection(NSRange(location: 4, length: 0), in: note)
        #expect(caret.range(in: note) == NSRange(location: 4, length: 0))
    }

    /// Reading view's blocks: a heading on line 3, a paragraph on lines 5 to 9 and another from line 10, in a
    /// note of 12 lines whose content ends at 900.
    private let reading = LinePositions(
        starts: [Start(line: 3, y: 200), Start(line: 5, y: 260), Start(line: 10, y: 660)],
        end: Start(line: 12, y: 900)
    )

    @Test func aBlockSharesItsHeightAmongItsLines() {
        #expect(reading.line(at: 260) == 5)
        #expect(reading.line(at: 460) == 7.5)
        #expect(reading.line(at: 780) == 11)
        #expect(reading.y(at: 7.5) == 460)
        #expect(reading.y(at: 11) == 780)
        #expect(reading.y(at: 40) == 900)
    }

    /// The properties and the frontmatter's lines come before the first block, and stand for the top of the note.
    @Test func aboveTheFirstBlockIsTheTop() {
        #expect(reading.line(at: 120) == 0)
        #expect(reading.line(at: 200) == 0)
        #expect(reading.y(at: 0) == 0)
        #expect(reading.y(at: 1.5) == 0)
        #expect(reading.y(at: 3) == 200)
    }

    @Test func goesBackToTheSameY() {
        for y in stride(from: 201.0, through: 900, by: 37) {
            #expect(abs(reading.y(at: reading.line(at: y)) - y) < 0.001)
        }
    }

    /// A paragraph split around an embed makes blocks that start on the same line. The first one holds the line.
    @Test func aBlockOnTheLineBeforeItAddsNothing() {
        let split = LinePositions(
            starts: [Start(line: 0, y: 28), Start(line: 2, y: 100), Start(line: 2, y: 400), Start(line: 4, y: 500)],
            end: Start(line: 5, y: 560)
        )
        #expect(split.y(at: 2) == 100)
        #expect(split.y(at: 3) == 300)
        #expect(split.line(at: 450) == 3.75)
    }
}
