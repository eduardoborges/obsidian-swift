import Foundation
import Testing
@testable import VaultKit

/// A ```base block changed from its embed's toolbar, which writes the new code into the note. Only the lines that differ
/// change.
@Suite struct CodeBlockEditTests {
    let note = """
        # Painel

        ```base
        filters: file.inFolder("Leituras")
        views:
          - type: table
            name: Do autor
        ```
        Depois

        """

    /// The note with block `index` holding `code`, after checking that the block reads back as `code`.
    private func writing(_ code: String, into text: String, block index: Int = 0) throws -> String {
        let span = try #require(LivePreview.analyze(text).renderedCodeBlocks[safe: index])
        let edit = try #require(span.replacingCode(with: code, in: text as NSString))
        let written = TextEdit.applying([edit], to: text)
        let check = try #require(LivePreview.analyze(written).renderedCodeBlocks[safe: index])
        #expect(check.code(in: written as NSString) == code)
        return written
    }

    @Test func writesOnlyTheLinesThatChange() throws {
        let text = note as NSString
        let span = try #require(LivePreview.analyze(note).renderedCodeBlocks.first)
        let code = span.code(in: text)
        let sorted = code + "    sort:\n      - property: autor\n        direction: ASC\n"
        let edit = try #require(span.replacingCode(with: sorted, in: text))
        #expect(edit.range == NSRange(location: text.range(of: "```\nDepois").location, length: 0))
        #expect(edit.replacement == "    sort:\n      - property: autor\n        direction: ASC\n")

        let renamed = try writing(code.replacingOccurrences(of: "Do autor", with: "Livros"), into: note)
        #expect(renamed == note.replacingOccurrences(of: "Do autor", with: "Livros"))
        #expect(span.replacingCode(with: code, in: text) == nil)
    }

    @Test func keepsTheIndentationOfABlockUnderAListItem() throws {
        let listed = "- Livros:\n\n  ```base\n  views:\n    - type: table\n      name: T\n  ```\n"
        let written = try writing("views:\n  - type: table\n    name: T\n    limit: 5\n", into: listed)
        #expect(written == "- Livros:\n\n  ```base\n  views:\n    - type: table\n      name: T\n      limit: 5\n  ```\n")
    }

    @Test func writesTheNotesLineBreaks() throws {
        let crlf = "```base\r\nviews:\r\n  - type: table\r\n    name: T\r\n```\r\nDepois\r\n"
        let written = try writing("views:\n  - type: table\n    name: T\n  - type: cards\n    name: C\n", into: crlf)
        #expect(written == "```base\r\nviews:\r\n  - type: table\r\n    name: T\r\n  - type: cards\r\n    name: C\r\n```\r\nDepois\r\n")
    }

    /// Obsidian's editor indents a block with tabs, which the base reads as four spaces each. A change rewrites the
    /// tab-indented lines with spaces, as Obsidian writes the whole block back with spaces.
    @Test func writesSpacesOverTabs() throws {
        let tabbed = "```base\nviews:\n\t- type: table\n\t  name: T\nfilters: x\n```\n"
        let code = BaseFile.yaml(ofCodeBlock: "views:\n\t- type: table\n\t  name: T\nfilters: x\n")
        let written = try writing(try BaseFileWriter.renamingView(0, to: "U", in: code), into: tabbed)
        #expect(written == "```base\nviews:\n    - type: table\n      name: U\nfilters: x\n```\n")
    }

    @Test func readsOtherFences() throws {
        let tildes = "~~~~base\nviews: []\n~~~~\nfim\n"
        #expect(try writing("views:\n  - type: list\n    name: L\n", into: tildes) == "~~~~base\nviews:\n  - type: list\n    name: L\n~~~~\nfim\n")
    }

    /// An unclosed block runs to the end of the note, which may have no final line break.
    @Test func writesABlockNothingCloses() throws {
        #expect(try writing("views: []\nfilters: x\n", into: "```base\nviews: []") == "```base\nviews: []\nfilters: x")
        #expect(try writing("filters: x\n", into: "```base\nviews: []") == "```base\nfilters: x")
        #expect(try writing("views: []\n", into: "```base") == "```base\nviews: []")
    }

    /// Reading view knows a block by its code and the line it started on, and edits above the block move that line.
    @Test func findsTheBlockThatHoldsTheCode() throws {
        let twice = "```base\nviews: []\n```\n\ntexto\n\n```base\nviews: []\n```\n> ```base\n> filters: x\n> ```\n"
        let first = try #require(LivePreview.renderedCodeBlock(holding: "views: []\n", language: "base", nearLine: 0, in: twice))
        let second = try #require(LivePreview.renderedCodeBlock(holding: "views: []\n", language: "base", nearLine: 5, in: twice))
        #expect(first.range.location == 0)
        #expect(second.range.location == (twice as NSString).range(of: "```base\nviews: []", options: .backwards).location)
        #expect(LivePreview.renderedCodeBlock(holding: "views: []\n", language: "query", nearLine: 0, in: twice) == nil)
        // The editor doesn't draw a block inside a quote, so nothing can write it.
        #expect(LivePreview.renderedCodeBlock(holding: "filters: x\n", language: "base", nearLine: 10, in: twice) == nil)
    }

    /// Reading view reads a block's code the same way the editor does, so a change from either one finds the block.
    @Test func readsTheSameCodeAsReadingView() throws {
        for text in [note, "- item\n\n  ```base\n  views: []\n  ```\n", "```base\n\tviews: []\n```\n"] {
            let reading = ReadingModel.blocksWithLines(for: text)
            let span = try #require(LivePreview.analyze(text).renderedCodeBlocks.first)
            let readingCode = reading.blocks.lazy.compactMap { block -> String? in
                switch block {
                case .code(_, let code): code
                case .list(let list): list.items.flatMap(\.blocks).compactMap { if case .code(_, let code) = $0 { code } else { nil } }.first
                default: nil
                }
            }.first
            #expect(readingCode?.trimmingTrailingLineBreaks == span.code(in: text as NSString).trimmingTrailingLineBreaks, "\(text)")
            #expect(LivePreview.renderedCodeBlock(holding: try #require(readingCode), language: "base", nearLine: 0, in: text) == span)
        }
    }

    @Test func countsLinesAsReadingViewDoes() throws {
        let text = "---\ntitle: x\n---\n\n# Painel\r\n\n```base\nviews: []\n```\n\ntexto\n\n```base\nviews: []\n```\n"
        let reading = ReadingModel.blocksWithLines(for: text)
        let readingLines = reading.blocks.indices.compactMap { index -> Int? in
            if case .code = reading.blocks[index] { reading.lines[index] } else { nil }
        }
        let spans = LivePreview.analyze(text).renderedCodeBlocks
        #expect(readingLines == spans.map { LivePreview.lineNumber(at: $0.range.location, in: text as NSString) })
        for (line, span) in zip(readingLines, spans) {
            #expect(LivePreview.renderedCodeBlock(holding: "views: []", language: "base", nearLine: line, in: text) == span)
        }
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
