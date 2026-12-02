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
        try expectEachNewIDNamesItsBlock(in: Self.note)
    }

    @Test func leavesQuotesCodeAndTablesInAListItemToTheItem() throws {
        let text = """
            - item

              > quote inside
            - next

            1. Run this:
               ```sh
               make
               ```
            2. Then this
            """
        #expect(NoteBlocks.blocks(in: text).map(\.text) == ["item", "next", "Run this:", "Then this"])
        try expectEachNewIDNamesItsBlock(in: text)
    }

    /// An id a link already reaches is kept, so picking the block again writes no second one.
    @Test func readsTheIdABlockAlreadyHas() throws {
        let text = """
            Para

            ^para

            > The quick gem.
            > Pen in hand.
            ^lazy

            > Quoted ^inline

            > [!note] Title
            > ^callout

            | a | b |
            |---|---|
            | 1 | 2 |
            ^table

            After
            """
        let blocks = NoteBlocks.blocks(in: text)
        #expect(blocks.map(\.text) == ["Para", "The quick gem. Pen in hand.", "Quoted", "Title", "| a | b | |---|---| | 1 | 2 |", "After"])
        #expect(blocks.map(\.id) == ["para", "lazy", "inline", "callout", "table", nil])
        for id in ["para", "lazy", "inline", "callout", "table"] {
            #expect(AnchorLocator.locate(.block(id), in: text) != nil, "\(id)")
        }
        try expectEachNewIDNamesItsBlock(in: text)

        // In code, `^id` is text.
        #expect(NoteBlocks.blocks(in: "> ```\n> code ^x").first?.id == nil)
    }

    /// Obsidian leaves comments out of the blocks it suggests and out of each block's text.
    @Test func leavesCommentsOut() throws {
        let text = """
            %% Só para mim. %%

            Texto %%nota%% visível

            %%
            Parágrafo escondido

            - item escondido ^oculto
            %%

            > %%
            > citação escondida
            > %%

            > Citação %%com nota%%

            %%
            comentário
            %% depois ^depois

            Fim
            """
        let blocks = NoteBlocks.blocks(in: text)
        #expect(blocks.map(\.text) == ["Texto visível", "Citação", "depois", "Fim"])
        #expect(blocks.map(\.id) == [nil, nil, "depois", nil])
        try expectEachNewIDNamesItsBlock(in: text)
    }

    /// The parser carries a paragraph on into a block comment right under it, but Obsidian ends the paragraph there.
    /// A new id goes before the comment, and an `^id` line after the comment names the comment.
    @Test func endsAParagraphWhereABlockCommentUnderItStarts() throws {
        let text = "Parágrafo\n%%\nnota\n%%\n\n^comentario\n\nOutro\n%%\nsem fim ^oculto\n"
        let blocks = NoteBlocks.blocks(in: text)
        #expect(blocks.map(\.text) == ["Parágrafo", "Outro"])
        #expect(blocks.map(\.id) == [nil, nil])
        #expect(blocks.map { (text as NSString).substring(with: $0.range) } == ["Parágrafo", "Outro"])
        #expect(TextEdit.applying([NoteBlocks.edit(adding: "a1b2c3", to: blocks[0], in: text)], to: text).hasPrefix("Parágrafo ^a1b2c3\n%%"))
        try expectEachNewIDNamesItsBlock(in: text)
    }

    @Test func splitsAParagraphWhereABlockCommentInsideItStarts() throws {
        let text = "linha\n%%\nnota\n%%\nmais texto\n"
        let blocks = NoteBlocks.blocks(in: text)
        #expect(blocks.map(\.text) == ["linha", "mais texto"])
        #expect(blocks.map { (text as NSString).substring(with: $0.range) } == ["linha", "mais texto"])
        #expect(TextEdit.applying([NoteBlocks.edit(adding: "a1b2c3", to: blocks[1], in: text)], to: text) == "linha\n%%\nnota\n%%\nmais texto ^a1b2c3\n")
        try expectEachNewIDNamesItsBlock(in: text)
    }

    @Test func splitsAParagraphAtEachBlockComment() throws {
        let text = "um\n%%\nx\n%%\ndois\n%%\ny\n%% três\nquatro\n"
        let blocks = NoteBlocks.blocks(in: text)
        #expect(blocks.map(\.text) == ["um", "dois", "três quatro"])
        #expect(blocks.map { (text as NSString).substring(with: $0.range) } == ["um", "dois", "três\nquatro"])
        try expectEachNewIDNamesItsBlock(in: text)
    }

    @Test func splitsAListItemsParagraphAtABlockComment() throws {
        let text = "- item\n  %%\n  nota\n  %%\n  mais\n- outro\n"
        let blocks = NoteBlocks.blocks(in: text)
        #expect(blocks.map(\.text) == ["item", "mais", "outro"])
        try expectEachNewIDNamesItsBlock(in: text)
    }

    /// After a block comment, an `^id` line names the comment, not the text above it.
    @Test func anIDLineRightAfterABlockCommentNamesNoParagraph() throws {
        let text = "texto\n%%\nnota\n%%\n^depois\n"
        let blocks = NoteBlocks.blocks(in: text)
        #expect(blocks.map(\.text) == ["texto"])
        #expect(blocks.map(\.id) == [nil])
        #expect(AnchorLocator.locate(.block("depois"), in: text)?.line == 4)
        try expectEachNewIDNamesItsBlock(in: text)
    }

    /// In Obsidian, a `%%note%%` that closes on its own line doesn't end the paragraph above it, so a new id goes after
    /// the comment, where Obsidian reads it.
    @Test func keepsAOneLineCommentInItsParagraph() throws {
        let text = "Texto\n%%nota%%\n\n- item\n  %%nota%%\n"
        let blocks = NoteBlocks.blocks(in: text)
        #expect(blocks.map(\.text) == ["Texto", "item"])
        #expect(NoteBlocks.blocks(in: "antes\n%%nota%%\ndepois\n").map(\.text) == ["antes depois"])
        #expect(TextEdit.applying([NoteBlocks.edit(adding: "a1b2c3", to: blocks[0], in: text)], to: text) == "Texto\n%%nota%% ^a1b2c3\n\n- item\n  %%nota%%\n")
        #expect(TextEdit.applying([NoteBlocks.edit(adding: "a1b2c3", to: blocks[1], in: text)], to: text) == "Texto\n%%nota%%\n\n- item\n  %%nota%% ^a1b2c3\n")
        try expectEachNewIDNamesItsBlock(in: text)
    }

    /// Gives each block without an id a new one, then reads the note again: the block has the id and every other
    /// block reads as before, a link to the id lands on the block's first line, and a second pick finds the id.
    private func expectEachNewIDNamesItsBlock(in text: String, sourceLocation: SourceLocation = #_sourceLocation) throws {
        let blocks = NoteBlocks.blocks(in: text)
        var generator = SeededRandom(seed: 7)
        for (index, block) in blocks.enumerated() where block.id == nil {
            let id = NoteBlocks.newID(avoiding: NoteBlocks.ids(in: text), using: &generator)
            let edited = TextEdit.applying([NoteBlocks.edit(adding: id, to: block, in: text)], to: text)
            let relisted = NoteBlocks.blocks(in: edited)
            #expect(relisted.map(\.text) == blocks.map(\.text), "block \(index)", sourceLocation: sourceLocation)
            #expect(relisted.map(\.id) == blocks.indices.map { $0 == index ? id : blocks[$0].id }, "block \(index)", sourceLocation: sourceLocation)
            let anchor = try #require(AnchorLocator.locate(.block(id), in: edited), "block \(index)", sourceLocation: sourceLocation)
            let line = (text as NSString).substring(to: block.range.location).count { $0.isNewline }
            #expect(anchor.line == line, "block \(index): \(edited[anchor.range])", sourceLocation: sourceLocation)
            #expect(NoteBlocks.locate(block, in: edited)?.id == id, "block \(index)", sourceLocation: sourceLocation)
        }
    }

    @Test func putsAnIdOnALineOfItsOwnWithBlankLinesAround() throws {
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

        let indented = "Para\n\n    indented code\n\nNext"
        #expect(TextEdit.applying([NoteBlocks.edit(adding: "abc123", to: NoteBlocks.blocks(in: indented)[1], in: indented)], to: indented)
            == "Para\n\n    indented code\n\n^abc123\n\nNext")
        try expectEachNewIDNamesItsBlock(in: indented)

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

    @Test func writesTheIdIntoAnotherNote() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "Plano.md")
        let text = "# Plano\n\nComprar pão\n\n- ligar para o banco\n"
        try Data(text.utf8).write(to: url)

        let block = try #require(NoteBlocks.blocks(in: text).first { $0.text == "ligar para o banco" })
        // Lines added above the block since it was listed don't lose it.
        try Data(("Nova linha\n" + text).utf8).write(to: url)
        var generator = SeededRandom(seed: 3)
        let id = try NoteBlocks.addID(to: block, inNoteAt: url, using: &generator)
        let written = try String(contentsOf: url, encoding: .utf8)
        #expect(written == "Nova linha\n# Plano\n\nComprar pão\n\n- ligar para o banco ^\(id)\n")
        let anchor = try #require(AnchorLocator.locate(.block(id), in: written))
        #expect(written[anchor.range].contains("banco"))

        // Picked again, the block keeps the id it has.
        #expect(try NoteBlocks.addID(to: block, inNoteAt: url) == id)
        #expect(try String(contentsOf: url, encoding: .utf8) == written)

        try Data("Outra coisa".utf8).write(to: url)
        #expect(throws: NoteBlockError.notFound) { try NoteBlocks.addID(to: block, inNoteAt: url) }
    }
}
