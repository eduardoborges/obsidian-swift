import Foundation
import Testing
@testable import VaultKit

/// A table, which the editor draws as a grid in place of its text.
@Suite struct LivePreviewTableTests {
    let note = "Antes\n\n| Nota | Link |\n| --- | --- |\n| a | [[Treino\\|treino]] ![[icone.png\\|24]] |\n\nDepois [[Fim]]\n"

    private func range(of text: String, in note: String) -> NSRange {
        (note as NSString).range(of: text)
    }

    @Test func hidesATableBehindItsDrawing() throws {
        let preview = LivePreview.analyze(note)
        let span = try #require(preview.renderedTables.first)
        let table = range(of: "| Nota | Link |\n| --- | --- |\n| a | [[Treino\\|treino]] ![[icone.png\\|24]] |\n", in: note)
        #expect(span.range == table)
        #expect(span.header == range(of: "| Nota | Link |\n", in: note))

        // The header's line stays for the drawing, and the rest folds away, until the caret goes in.
        let hidden = preview.hidden.filter { $0.revealRange == table }
        #expect(hidden.map(\.range) == [span.header, NSRange(location: NSMaxRange(span.header), length: NSMaxRange(table) - NSMaxRange(span.header))])
        #expect(hidden.map(\.foldsLines) == [false, true])
        #expect(hidden.allSatisfy { $0.isHidden(for: NSRange(location: 2, length: 0)) })
        #expect(hidden.allSatisfy { $0.isHidden(for: NSRange(location: NSMaxRange(table), length: 0)) })
        #expect(hidden.allSatisfy { !$0.isHidden(for: NSRange(location: table.location, length: 0)) })
        #expect(hidden.allSatisfy { !$0.isHidden(for: NSRange(location: table.location + 20, length: 0)) })
    }

    /// The grid shows what's in the cells, so the links, embeds and syntax there get nothing of their own.
    @Test func leavesTheCellsToTheGrid() {
        let preview = LivePreview.analyze(note)
        let nsText = note as NSString
        #expect(preview.links.map { nsText.substring(with: $0.range) } == ["Fim"])
        #expect(preview.embeds.isEmpty)
        let table = preview.renderedTables[0].range
        #expect(preview.hidden.filter { NSLocationInRange($0.range.location, table) }.allSatisfy { $0.revealRange == table })
    }

    @Test func leavesTablesInListsAndQuotesAsText() {
        for text in ["- item\n\n  | a | b |\n  | - | - |\n  | 1 | 2 |\n", "> | a | b |\n> | - | - |\n> | 1 | 2 |\n"] {
            let preview = LivePreview.analyze(text)
            #expect(preview.renderedTables.isEmpty, "\(text)")
            #expect(preview.blocks.contains { $0.kind == .table })
        }
    }

    /// cmark starts the table on the paragraph line above its header, which stays text.
    @Test func startsTheGridAtTheHeader() throws {
        let text = "Intro [[Nota]]\n| a | b |\n| - | - |\n| 1 | 2 |\n"
        let preview = LivePreview.analyze(text)
        let span = try #require(preview.renderedTables.first)
        #expect(span.range == range(of: "| a | b |\n| - | - |\n| 1 | 2 |\n", in: text))
        #expect(preview.links.count == 1)
    }

    /// At the end of the note, the caret after the last row is still in the table.
    @Test func showsATableWithTheCaretAtTheEndOfTheNote() throws {
        let text = "| a |\n| - |\n| 1 |"
        let preview = LivePreview.analyze(text)
        let span = try #require(preview.renderedTables.first)
        #expect(span.range == NSRange(location: 0, length: (text as NSString).length))
        let syntax = preview.hidden.filter { $0.revealRange == span.range }
        #expect(syntax.allSatisfy { !$0.isHidden(for: NSRange(location: (text as NSString).length, length: 0)) })
    }

    @Test func placesTheCaretAroundTheTable() throws {
        let text = note as NSString
        let span = try #require(LivePreview.analyze(note).renderedTables.first)
        #expect(span.editingCaret == span.header.location)
        #expect(span.exit(forward: true, in: text) == .caret(NSMaxRange(span.range)))
        #expect(span.exit(forward: false, in: text) == .caret(6))
        #expect(try #require(span.table(in: text)).text(at: .init(row: 1, column: 1)) == "[[Treino\\|treino]] ![[icone.png\\|24]]")

        // Typing with the widget selected starts a line under the table, after a blank line.
        let edit = span.insertion(in: text)
        #expect(edit.range == NSRange(location: NSMaxRange(span.range) - 1, length: 0))
        #expect(edit.replacement == "\n\n")
        #expect(edit.caret == NSMaxRange(span.range) + 1)

        let underFrontmatter = "---\na: 1\n---\n| a |\n| - |\n"
        let first = try #require(LivePreview.analyze(underFrontmatter).renderedTables.first)
        #expect(first.exit(forward: false, in: underFrontmatter as NSString) == .none)
    }

    /// The sample vault's note of tables, which the driver's table steps edit.
    @Test func drawsEveryTableInTheSampleVault() throws {
        let text = try String(contentsOf: sampleVault.appending(path: "Tabelas.md"), encoding: .utf8)
        let tables = LivePreview.analyze(text).renderedTables.compactMap { $0.table(in: text as NSString) }
        #expect(tables.map(\.columnCount) == [3, 2, 2, 2, 3, 7, 2, 1])
        #expect(tables.map(\.rowCount) == [4, 3, 3, 3, 3, 2, 2, 2])
        #expect(tables[0].alignments == [.left, .center, .right])
        #expect(tables[3].text(at: .init(row: 1, column: 0)) == "`a \\| b`")
        #expect(tables[4].text(at: .init(row: 1, column: 1)) == "")
        #expect(tables[4].text(at: .init(row: 2, column: 2)) == "3")
        #expect(tables[6].blockID != nil)
    }

    /// Typing in a cell's text re-reads only the table, and the tracker gets what a full analysis gets.
    @Test func followsEditsInTheTable() throws {
        let text = NSMutableString(string: "# Notas\n\n" + note + "\n" + (1...20).map { "Parágrafo \($0)\n\n" }.joined())
        let tracker = LivePreviewTracker(text)
        let cell = text.range(of: "| a |")
        text.replaceCharacters(in: NSRange(location: cell.location + 2, length: 1), with: "abc")
        tracker.update(text, after: .init(range: NSRange(location: cell.location + 2, length: 3), changeInLength: 2))
        #expect(tracker.preview == LivePreview.analyze(text as String))
        let span = try #require(tracker.preview.renderedTables.first)
        #expect(try #require(span.table(in: text)).text(at: .init(row: 1, column: 0)) == "abc")
    }
}
