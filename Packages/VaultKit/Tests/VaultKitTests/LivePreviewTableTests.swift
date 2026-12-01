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

    /// Obsidian's Live Preview reads a line in a list or a quote as the list's or the quote's text, never as a
    /// table row, and draws a callout whole only when no quote holds it.
    @Test func leavesTablesInListsAndQuotesAsText() {
        for text in [
            "- item\n\n  | a | b |\n  | - | - |\n  | 1 | 2 |\n",
            "> | a | b |\n> | - | - |\n> | 1 | 2 |\n",
            "> Citação\n> > [!note]\n> > | a | b |\n> > | - | - |\n",
            "- > [!note]\n  > | a | b |\n  > | - | - |\n",
        ] {
            let preview = LivePreview.analyze(text)
            #expect(preview.renderedTables.isEmpty, "\(text)")
            #expect(preview.blocks.contains { $0.kind == .table })
        }
    }

    /// Obsidian draws a callout whole, as reading view does, so a table anywhere in it shows as a table. The grid
    /// starts at its header, under the callout's title.
    @Test func drawsATableInACallout() throws {
        let text = "> [!note] Título\n> | a | b |\n> | - | - |\n> | 1 | 2 |\n>\n> Depois [[Fim]]\n"
        let preview = LivePreview.analyze(text)
        let span = try #require(preview.renderedTables.first)
        #expect(span.range == range(of: "> | a | b |\n> | - | - |\n> | 1 | 2 |\n", in: text))
        #expect(span.header == range(of: "> | a | b |\n", in: text))
        // The drawing hangs from the header past its marks, which stay hidden with the caret in the table.
        #expect(span.anchor == span.header.location + 2)
        #expect(span.editingCaret == span.anchor)
        #expect(span.listDepth == nil)
        #expect(try #require(span.table(in: text as NSString)).text(at: .init(row: 1, column: 1)) == "2")
        #expect(preview.blocks.contains { $0.kind == .callout(kind: "note") })
        #expect(preview.links.map { (text as NSString).substring(with: $0.range) } == ["Fim"])

        for nested in [
            "> [!note]\n> > [!tip]\n> > | a | b |\n> > | - | - |\n",
            "> [!note]\n> > | a | b |\n> > | - | - |\n",
            "> [!note]\n> - item\n>\n>   | a | b |\n>   | - | - |\n",
        ] {
            #expect(LivePreview.analyze(nested).renderedTables.count == 1, "\(nested)")
        }
        let inList = try #require(LivePreview.analyze("> [!note]\n> - item\n>   - sub\n>\n>     | a |\n>     | - |\n").renderedTables.first)
        #expect(inList.listDepth == 1)
        #expect(inList.anchor == inList.header.location + 6)
    }

    /// Typing with a callout's table selected starts a paragraph under it, in the callout.
    @Test func placesTextTypedUnderATableInACalloutInIt() throws {
        let text = "> [!note]\n> | a | b |\n> | - | - |\n> | 1 | 2 |\n"
        let span = try #require(LivePreview.analyze(text).renderedTables.first)
        let edit = span.insertion(in: text as NSString)
        let result = (text as NSString).replacingCharacters(in: edit.range, with: edit.replacement)
        #expect(result == text + ">\n> \n")
        #expect(edit.caret == (result as NSString).length - 1)

        let inList = "> [!note]\n> - item\n>\n>   | a |\n>   | - |\n"
        let listSpan = try #require(LivePreview.analyze(inList).renderedTables.first)
        let listEdit = listSpan.insertion(in: inList as NSString)
        #expect((inList as NSString).replacingCharacters(in: listEdit.range, with: listEdit.replacement) == inList + ">\n>   \n")
    }

    /// A line right under a callout's table, outside the callout or in an outer one, stays out of the paragraph
    /// that typing with the table selected starts.
    @Test(arguments: [
        // The note, and the note with `x` typed.
        ("> [!note]\n> | a | b |\n> | - | - |\n> | 1 | 2 |\nFora\n", "> [!note]\n> | a | b |\n> | - | - |\n> | 1 | 2 |\n>\n> x\n\nFora\n"),
        ("> [!note]\n> > [!tip]\n> > | a |\n> > | - |\n> > | 1 |\n> Fora\n", "> [!note]\n> > [!tip]\n> > | a |\n> > | - |\n> > | 1 |\n>>\n> > x\n>\n> Fora\n"),
    ])
    func keepsTheLineUnderACalloutsTableOutOfTypedText(before: String, after: String) throws {
        let span = try #require(LivePreview.analyze(before).renderedTables.first)
        let edit = span.insertion(in: before as NSString)
        let caret = try #require(edit.caret)
        let inserted = (before as NSString).replacingCharacters(in: edit.range, with: edit.replacement)
        let result = (inserted as NSString).replacingCharacters(in: NSRange(location: caret, length: 0), with: "x")
        #expect(result == after)
        // The paragraph is in the table's callout, and the line under it isn't.
        let preview = LivePreview.analyze(result)
        let table = try #require(preview.renderedTables.first).range
        let callout = try #require(preview.blocks.last { block in
            if case .callout = block.kind { NSLocationInRange(table.location, block.range) } else { false }
        })
        #expect(NSLocationInRange((result as NSString).range(of: "x\n").location, callout.range))
        #expect(!NSLocationInRange((result as NSString).range(of: "Fora").location, callout.range))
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

    /// Text typed on the blank line under a table would turn that line, and the paragraph under it, into rows, so
    /// it gets blank lines around it. A row typed there with its pipe stays a row.
    @Test(arguments: [
        // The note with the caret at ‸, what's typed, and the note after.
        ("| a | b |\n| - | - |\n| 1 | 2 |\n‸\nDepois\n", "x", "| a | b |\n| - | - |\n| 1 | 2 |\n\nx\n\nDepois\n"),
        ("| a | b |\n| - | - |\n| 1 | 2 |\n‸", "x", "| a | b |\n| - | - |\n| 1 | 2 |\n\nx"),
        ("| a | b |\n| - | - |\n| 1 | 2 |\n‸\n\nDepois\n", "x", "| a | b |\n| - | - |\n| 1 | 2 |\n\nx\n\nDepois\n"),
        ("| a | b |\r\n| - | - |\r\n| 1 | 2 |\r\n  ‸\r\nDepois", "x", "| a | b |\r\n| - | - |\r\n| 1 | 2 |\r\n  \r\nx\r\n\r\nDepois"),
        // In a callout, on the line with only its marks, where Esc in a cell leaves the caret. Each line keeps the
        // marks of the quote it's in, with or without pipes around the table.
        ("> [!note]\n> | a | b |\n> | - | - |\n> | 1 | 2 |\n>‸\n> Depois\n", "x", "> [!note]\n> | a | b |\n> | - | - |\n> | 1 | 2 |\n>\n> x\n>\n> Depois\n"),
        ("> [!note]\n> a | b\n> -- | --\n> 1 | 2\n> ‸\n", "x", "> [!note]\n> a | b\n> -- | --\n> 1 | 2\n> \n> x\n"),
        ("> [!note]\n> - item\n>\n>   | a | b |\n>   | - | - |\n>   | 1 | 2 |\n>‸\nFora\n", "x", "> [!note]\n> - item\n>\n>   | a | b |\n>   | - | - |\n>   | 1 | 2 |\n>\n>   x\n\nFora\n"),
    ])
    func keepsTypingUnderATableOutOfIt(before: String, typed: String, after: String) throws {
        let caret = (before as NSString).range(of: "‸").location
        let text = before.replacingOccurrences(of: "‸", with: "")
        let span = try #require(LivePreview.analyze(text).renderedTables.first)
        let edit = try #require(span.separatedTyping(typed, at: caret, in: text as NSString))
        let result = (text as NSString).replacingCharacters(in: edit.range, with: edit.replacement)
        #expect(result == after)
        #expect(edit.caret == (after as NSString).range(of: typed, options: .backwards).location + 1)
        // An input method gets the line breaks first, and the caret where its text goes.
        let breaks = try #require(span.separatedTyping(typed, at: caret, in: text as NSString, insertsTyped: false))
        #expect(breaks.replacement == edit.replacement.replacingOccurrences(of: typed, with: ""))
        #expect(breaks.caret == edit.caret.map { $0 - 1 })
        let tables = LivePreview.analyze(result).renderedTables
        #expect(try #require(tables.first?.table(in: result as NSString)).rowCount == 2)
    }

    @Test func leavesARowTypedUnderATableAlone() throws {
        let text = "| a | b |\n| - | - |\n| 1 | 2 |\n\nDepois\n"
        let span = try #require(LivePreview.analyze(text).renderedTables.first)
        let blank = NSMaxRange(span.range)
        #expect(span.separation(forTyping: "|", at: blank, in: text as NSString) == nil)
        #expect(span.separation(forTyping: "\n", at: blank, in: text as NSString) == nil)
        #expect(span.separation(forTyping: " ", at: blank, in: text as NSString) == nil)
        // Not on the line right under the table, nor inside it.
        #expect(span.separation(forTyping: "x", at: blank + 1, in: text as NSString) == nil)
        #expect(span.separation(forTyping: "x", at: 3, in: text as NSString) == nil)
        // Obsidian reads a table without outer pipes by the pipes in its rows.
        let bare = "a | b\n--- | ---\n1 | 2\n\n"
        let bareSpan = try #require(LivePreview.analyze(bare).renderedTables.first)
        #expect(bareSpan.separation(forTyping: "x", at: NSMaxRange(bareSpan.range), in: bare as NSString) == nil)
        // A blank line ends the callout, so text typed there is a paragraph after it.
        let callout = "> [!note]\n> | a |\n> | - |\n> | 1 |\n\nDepois\n"
        let calloutSpan = try #require(LivePreview.analyze(callout).renderedTables.first)
        #expect(calloutSpan.separation(forTyping: "x", at: NSMaxRange(calloutSpan.range), in: callout as NSString) == nil)
        let quoted = "> [!note]\n> | a |\n> | - |\n> | 1 |\n>\n"
        let quotedSpan = try #require(LivePreview.analyze(quoted).renderedTables.first)
        #expect(quotedSpan.separation(forTyping: "| 2 |", at: NSMaxRange(quotedSpan.range) + 1, in: quoted as NSString) == nil)
        #expect(quotedSpan.separation(forTyping: "x", at: NSMaxRange(quotedSpan.range) + 1, in: quoted as NSString) != nil)
        // Before the marks, as with the row a cell's edit adds under the table.
        #expect(quotedSpan.separation(forTyping: "x", at: NSMaxRange(quotedSpan.range), in: quoted as NSString) == nil)
        #expect(quotedSpan.separation(forTyping: "> |   |\n", at: NSMaxRange(quotedSpan.range), in: quoted as NSString) == nil)
        let spaced = "> [!note]\n> | a |\n> | - |\n> | 1 |\n> \n> Depois\n"
        let spacedSpan = try #require(LivePreview.analyze(spaced).renderedTables.first)
        #expect(spacedSpan.separation(forTyping: "x", at: NSMaxRange(spacedSpan.range), in: spaced as NSString) == nil)
        #expect(spacedSpan.separation(forTyping: "x", at: NSMaxRange(spacedSpan.range) + 1, in: spaced as NSString) != nil)
        #expect(spacedSpan.separation(forTyping: "x", at: NSMaxRange(spacedSpan.range) + 2, in: spaced as NSString) != nil)
    }

    @Test func placesTheCaretAroundTheTable() throws {
        let text = note as NSString
        let span = try #require(LivePreview.analyze(note).renderedTables.first)
        #expect(span.editingCaret == span.header.location)
        #expect(span.anchor == span.header.location)
        #expect(span.exit(forward: true, in: text) == .caret(NSMaxRange(span.range)))
        #expect(span.exit(forward: false, in: text) == .caret(6))
        #expect(try #require(span.table(in: text)).text(at: .init(row: 1, column: 1)) == "[[Treino\\|treino]] ![[icone.png\\|24]]")

        // Typing with the widget selected starts a line under the table, after a blank line.
        let edit = span.insertion(in: text)
        #expect(edit.range == NSRange(location: NSMaxRange(span.range) - 1, length: 0))
        #expect(edit.replacement == "\n\n")
        #expect(edit.caret == NSMaxRange(span.range) + 1)
        // A line right under the table gets a blank line above it too.
        let heading = "| a |\n| - |\n| 1 |\n# Fim\n"
        let headingEdit = try #require(LivePreview.analyze(heading).renderedTables.first).insertion(in: heading as NSString)
        #expect(headingEdit.replacement == "\n\n\n")
        #expect(headingEdit.caret == headingEdit.range.location + 2)

        let underFrontmatter = "---\na: 1\n---\n| a |\n| - |\n"
        let first = try #require(LivePreview.analyze(underFrontmatter).renderedTables.first)
        #expect(first.exit(forward: false, in: underFrontmatter as NSString) == .none)
    }

    /// The sample vault's note of tables, which the driver's table steps edit.
    @Test func drawsEveryTableInTheSampleVault() throws {
        let text = try String(contentsOf: sampleVault.appending(path: "Tabelas.md"), encoding: .utf8)
        let tables = LivePreview.analyze(text).renderedTables.compactMap { $0.table(in: text as NSString) }
        #expect(tables.map(\.columnCount) == [3, 2, 2, 2, 3, 7, 2, 2, 10, 10, 2, 1])
        #expect(tables.map(\.rowCount) == [4, 3, 3, 3, 3, 2, 2, 3, 2, 3, 5, 2])
        // The tables in callouts, the second one in a list item. The tables in a plain list or quote stay text.
        #expect(tables[7].alignments == [.left, .right])
        #expect(tables[7].text(at: .init(row: 2, column: 0)) == "Chá")
        #expect(tables[8].text(at: .init(row: 1, column: 6)) == "Relendo")
        #expect(tables[0].alignments == [.left, .center, .right])
        #expect(tables[3].text(at: .init(row: 1, column: 0)) == "`a \\| b`")
        #expect(tables[4].text(at: .init(row: 1, column: 1)) == "")
        #expect(tables[4].text(at: .init(row: 2, column: 2)) == "3")
        #expect(tables[6].blockID != nil)
    }

    /// Typing in a callout's table, or in its title, gets the tracker what a full analysis gets.
    @Test func followsEditsInACalloutsTable() throws {
        let text = NSMutableString(string: "# Notas\n\n> [!note] Título\n> | a | b |\n> | - | - |\n> | 1 | 2 |\n\n" + (1...20).map { "Parágrafo \($0)\n\n" }.joined())
        let tracker = LivePreviewTracker(text)
        let cell = text.range(of: "| 1 |")
        text.replaceCharacters(in: NSRange(location: cell.location + 2, length: 1), with: "abc")
        tracker.update(text, after: .init(range: NSRange(location: cell.location + 2, length: 3), changeInLength: 2))
        #expect(tracker.preview == LivePreview.analyze(text as String))
        #expect(try #require(tracker.preview.renderedTables.first?.table(in: text)).text(at: .init(row: 1, column: 0)) == "abc")

        // Without its type, the callout is a quote, and its table goes back to text.
        let type = text.range(of: "[!note] ")
        text.replaceCharacters(in: type, with: "")
        tracker.update(text, after: .init(range: NSRange(location: type.location, length: 0), changeInLength: -type.length))
        #expect(tracker.preview == LivePreview.analyze(text as String))
        #expect(tracker.preview.renderedTables.isEmpty)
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
