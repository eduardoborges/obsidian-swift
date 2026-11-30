import Foundation
import Testing
@testable import VaultKit

@Suite struct NoteBlocksTests {
    static let note = """
        ---
        tags: [a]
        ---
        Intro paragraph
        over two lines

        - item one
        - [ ] task two ^abc
          - nested item

        > quote line
        > more

        > [!note] Title
        > body

        | a | b |
        |---|---|
        | 1 | 2 |
        Next to the table

        ```swift
        let x = 1
        ```

        ^code1

        ## Heading

        Last ^last
        """

    @Test func listsParagraphsListItemsAndWholeBlocks() {
        let blocks = NoteBlocks.blocks(in: Self.note)
        #expect(blocks.map(\.text) == [
            "Intro paragraph over two lines",
            "item one",
            "task two",
            "nested item",
            "quote line more",
            "Title body",
            "| a | b | |---|---| | 1 | 2 | Next to the table",
            "let x = 1",
            "Last",
        ])
        #expect(blocks.map(\.id) == [nil, nil, "abc", nil, nil, nil, nil, "code1", "last"])
        #expect(blocks.map(\.placement) == [.endOfLine, .endOfLine, .endOfLine, .endOfLine, .ownLine, .ownLine, .ownLine, .ownLine, .endOfLine])
    }

    /// Each new id, once written, takes a link to the block it was made for.
    @Test func aNewIdNamesItsBlock() throws {
        var generator = SeededRandom(seed: 7)
        for (index, block) in NoteBlocks.blocks(in: Self.note).enumerated() where block.id == nil {
            let id = NoteBlocks.newID(avoiding: NoteBlocks.ids(in: Self.note), using: &generator)
            let edited = TextEdit.applying([NoteBlocks.edit(adding: id, to: block, in: Self.note)], to: Self.note)
            let anchor = try #require(AnchorLocator.locate(.block(id), in: edited), "block \(index)")
            let firstWord = try #require(block.text.split(separator: " ").first)
            #expect(edited[anchor.range].contains(firstWord), "block \(index): \(edited[anchor.range])")
            // The rest of the note reads the same.
            #expect(NoteBlocks.blocks(in: edited).count == NoteBlocks.blocks(in: Self.note).count)
        }
    }

    @Test func putsAnIdOnALineOfItsOwnWithBlankLinesAround() {
        let text = "> quote\nstill quote\n\nAfter"
        let block = NoteBlocks.blocks(in: text)[0]
        #expect(TextEdit.applying([NoteBlocks.edit(adding: "a1b2c3", to: block, in: text)], to: text)
            == "> quote\nstill quote\n\n^a1b2c3\n\nAfter")

        let table = "| a |\n|---|\n| 1 |\n\n- next"
        #expect(TextEdit.applying([NoteBlocks.edit(adding: "ffffff", to: NoteBlocks.blocks(in: table)[0], in: table)], to: table)
            == "| a |\n|---|\n| 1 |\n\n^ffffff\n\n- next")

        let code = "```\nx\n```\nText"
        #expect(TextEdit.applying([NoteBlocks.edit(adding: "000000", to: NoteBlocks.blocks(in: code)[0], in: code)], to: code)
            == "```\nx\n```\n\n^000000\n\nText")

        let last = "> end"
        #expect(TextEdit.applying([NoteBlocks.edit(adding: "abcdef", to: NoteBlocks.blocks(in: last)[0], in: last)], to: last)
            == "> end\n\n^abcdef")
    }

    @Test func endsALineWithTheId() {
        let text = "- one\n- two\n\nPara 📓"
        let blocks = NoteBlocks.blocks(in: text)
        #expect(TextEdit.applying([NoteBlocks.edit(adding: "a1b2c3", to: blocks[1], in: text)], to: text) == "- one\n- two ^a1b2c3\n\nPara 📓")
        #expect(TextEdit.applying([NoteBlocks.edit(adding: "a1b2c3", to: blocks[2], in: text)], to: text) == "- one\n- two\n\nPara 📓 ^a1b2c3")
    }

    @Test func makesSixHexDigitsNoBlockHas() {
        var generator = SeededRandom(seed: 1)
        let first = NoteBlocks.newID(avoiding: [], using: &generator)
        #expect(first.count == 6)
        #expect(first.allSatisfy { $0.isHexDigit && !$0.isUppercase })

        var again = SeededRandom(seed: 1)
        let second = NoteBlocks.newID(avoiding: [first.uppercased()], using: &again)
        #expect(second != first)
    }

    @Test func findsABlockAgainAfterTheNoteChanged() throws {
        let text = "First\n\nSecond\n\nFirst"
        let block = NoteBlocks.blocks(in: text)[2]
        let moved = try #require(NoteBlocks.locate(block, in: "New\n\nFirst\n\nSecond\n\nFirst"))
        #expect(moved.range.location == 20)
        #expect(NoteBlocks.locate(block, in: "Gone") == nil)
    }
}
