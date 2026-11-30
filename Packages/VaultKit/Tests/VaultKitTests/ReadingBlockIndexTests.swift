import Foundation
import Testing
@testable import VaultKit

@Suite struct ReadingBlockIndexTests {
    let welcome: String

    init() throws {
        welcome = try NoteStore.load(sampleVault.appending(path: "Bem-vindo.md")).text
    }

    @Test(arguments: [
        (4, 0),  // # Bem-vindo
        (6, 1),  // Este é um vault de teste…
        (8, 2),  // Notas por área:
        (10, 3), // - [[Ideias soltas]]
        (14, 4), // > Use **Cmd+O**…
        (16, 5), // #guia/inicio
    ])
    func findsTheBlockThatHoldsALine(line: Int, block: Int) {
        #expect(ReadingModel.blockIndex(containingLine: line, in: welcome) == block)
    }

    @Test func pointsTheFrontmatterAtTheFirstBlockAndThePastAtTheLast() {
        #expect(ReadingModel.blockIndex(containingLine: 1, in: welcome) == 0)
        #expect(ReadingModel.blockIndex(containingLine: 99, in: welcome) == ReadingModel.blocks(for: welcome).count - 1)
        #expect(ReadingModel.blockIndex(containingLine: 0, in: "") == nil)
    }

    @Test func matchesTheBlocksReadingViewShows() throws {
        let blocks = ReadingModel.blocks(for: welcome)
        let index = try #require(ReadingModel.blockIndex(containingLine: 10, in: welcome))
        guard case .list(let list) = blocks[index] else {
            Issue.record("Expected the list, got \(blocks[index])")
            return
        }
        #expect(list.items.count == 3)
    }
}
