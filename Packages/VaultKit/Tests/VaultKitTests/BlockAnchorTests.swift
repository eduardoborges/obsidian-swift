import Foundation
import Testing
@testable import VaultKit

@Suite struct BlockAnchorTests {
    let references: String

    init() throws {
        references = try NoteStore.load(sampleVault.appending(path: "Projetos/Referências.md")).text
    }

    /// The index in `ReadingModel.blocks(for:)` of the top-level block that `^id` names.
    private func blockIndex(ofBlockID id: String, in note: String) -> Int? {
        ReadingModel.line(ofBlockID: id, in: note).flatMap { ReadingModel.blockIndex(containingLine: $0, in: note) }
    }

    /// The block `^id` names, without the anchor reading view wraps it in.
    private func block(_ id: String, in note: String) -> Block? {
        guard let index = blockIndex(ofBlockID: id, in: note) else { return nil }
        let block = ReadingModel.blocks(for: note)[index]
        if case .anchored(let anchor, let inner) = block, anchor == id { return inner }
        return block
    }

    @Test func findsABlockWhoseLineEndsInTheID() throws {
        guard case .paragraph = try #require(block("apoio", in: references)) else {
            Issue.record("^apoio ends a paragraph")
            return
        }
        guard case .list = try #require(block("clean-code", in: references)) else {
            Issue.record("^clean-code ends a list item")
            return
        }
    }

    @Test func givesAnIDOnItsOwnLineToTheBlockAbove() throws {
        // `^citacao` follows the quote after a blank line, so it names the quote, not a paragraph of its own.
        guard case .quote = try #require(block("citacao", in: references)) else {
            Issue.record("^citacao names the quote above it")
            return
        }
        // Line 15 is the quote's line, two above the id.
        #expect(ReadingModel.line(ofBlockID: "citacao", in: references) == 15)
        let table = "| a | b |\n| - | - |\n| 1 | 2 |\n\n^tabela\n\nAfter."
        #expect(blockIndex(ofBlockID: "tabela", in: table) == 0)
        #expect(ReadingModel.line(ofBlockID: "tabela", in: table) == 2)
    }

    @Test func keepsAnIDThatContinuesAParagraph() {
        // Without a blank line, the id's line is still part of the paragraph above.
        let note = "# Title\n\nFirst line\n^junto\n\nNext."
        #expect(blockIndex(ofBlockID: "junto", in: note) == 1)
        // As the first block, an id alone names itself.
        #expect(blockIndex(ofBlockID: "solo", in: "^solo\n\nText") == 0)
    }

    @Test func ignoresIDsInCodeAndOnesThatArentThere() {
        #expect(blockIndex(ofBlockID: "nao-e-bloco", in: references) == nil)
        #expect(blockIndex(ofBlockID: "nada", in: references) == nil)
        // A longer id that ends the same way isn't a match.
        #expect(blockIndex(ofBlockID: "code", in: references) == nil)
    }
}
