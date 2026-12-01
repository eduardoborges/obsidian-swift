import Foundation
import Testing
@testable import VaultKit

struct ReadingFoldingTests {
    private let note = """
        ---
        tags: a
        ---
        # Um
        texto

        ## Dois
        - item
          - filho

        Título
        ===
        fim
        """

    @Test func blocksKnowTheLineTheyStartOn() {
        let (blocks, lines) = ReadingModel.blocksWithLines(for: note)
        #expect(blocks.count == lines.count)
        #expect(lines == [3, 4, 6, 7, 10, 12])
        guard case .list(let list) = blocks[3] else {
            Issue.record("no list: \(blocks[3])")
            return
        }
        #expect(list.items.first?.line == 7)
    }

    @Test func aFoldedHeadingHidesItsSection() {
        let (blocks, lines) = ReadingModel.blocksWithLines(for: note)
        #expect(ReadingFolding.hiddenBlocks(blocks, lines: lines, folded: [6]) == IndexSet(integersIn: 3...3))
        // The setext heading is a level 1 too, so it ends the section of `# Um`.
        #expect(ReadingFolding.hiddenBlocks(blocks, lines: lines, folded: [3]) == IndexSet(integersIn: 1...3))
        // The last section runs to the end of the note.
        #expect(ReadingFolding.hiddenBlocks(blocks, lines: lines, folded: [10]) == IndexSet(integer: 5))
        #expect(ReadingFolding.hiddenBlocks(blocks, lines: lines, folded: []).isEmpty)
    }

    @Test func nestedFoldsHideWhatTheOuterOneDoes() {
        let (blocks, lines) = ReadingModel.blocksWithLines(for: note)
        #expect(ReadingFolding.hiddenBlocks(blocks, lines: lines, folded: [3, 6]) == IndexSet(integersIn: 1...3))
        #expect(ReadingFolding.headings(hiding: 3, in: blocks, lines: lines, folded: [3, 6]) == [3, 6])
        #expect(ReadingFolding.headings(hiding: 3, in: blocks, lines: lines, folded: [6]) == [6])
        #expect(ReadingFolding.headings(hiding: 4, in: blocks, lines: lines, folded: [3, 6]).isEmpty)
    }

    @Test func aHeadingWithABlockIDStillFolds() {
        let (blocks, lines) = ReadingModel.blocksWithLines(for: "## A ^id\ntexto\n## B\n")
        #expect(ReadingFolding.hiddenBlocks(blocks, lines: lines, folded: [0]) == IndexSet(integer: 1))
    }

    @Test func calloutsKnowTheirLine() {
        let (blocks, _) = ReadingModel.blocksWithLines(for: "---\na: 1\n---\ntexto\n\n> [!tip]- Dica\n> corpo\n> > [!todo]+ Dentro\n> > mais\n")
        guard case .callout(let callout) = blocks.last else {
            Issue.record("no callout: \(blocks)")
            return
        }
        #expect(callout.line == 5)
        #expect(callout.fold == .folded)
        let nested = callout.blocks.compactMap { block -> Callout? in
            if case .callout(let inner) = block { inner } else { nil }
        }
        #expect(nested.first?.line == 7)
        #expect(nested.first?.fold == .open)
    }

    @Test func keepsTheFootnotesOutOfTheLastSection() {
        let (blocks, lines) = ReadingModel.blocksWithLines(for: "# A\n\nText[^1] here.\n\n# B\n\nMore.\n\n[^1]: The note.\n")
        #expect(lines == [0, 2, 4, 6, 8])
        #expect(ReadingFolding.hiddenBlocks(blocks, lines: lines, folded: [4]) == IndexSet(integer: 3))
        #expect(ReadingFolding.headings(hiding: 4, in: blocks, lines: lines, folded: [0, 4]).isEmpty)
        // A reference under a folded heading tells reading view which fold to open.
        #expect(ReadingFolding.headings(hiding: 1, in: blocks, lines: lines, folded: [0]) == [0])
    }

    @Test func foldLinesMatchTheEditors() {
        let text = note as NSString
        let ranges = FoldRanges(note)
        let headerLines = NoteLines.lines(at: ranges.folds.map(\.header.location), in: text)
        #expect(headerLines == [3, 6, 7])
        let (_, lines) = ReadingModel.blocksWithLines(for: note)
        #expect(Set(headerLines).isSubset(of: Set(lines)))
    }
}
