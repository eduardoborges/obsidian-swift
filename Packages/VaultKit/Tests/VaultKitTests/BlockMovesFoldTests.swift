import Foundation
import Testing
@testable import VaultKit

/// How line moves treat folds that hide less than their section, and what reading view hides under a folded list
/// item. Carets and selections are marked as in `BlockMovesTests`.
@Suite struct BlockMovesFoldTests {
    // MARK: Folds smaller than their section

    /// `## A` folded over `text a` alone, after `new` was typed under it.
    static let typedUnder = "## A\nnew\ntext a\n## B\nb\n## C\nc\n"

    static func typedUnderFold(in text: String) throws -> FoldRanges.Fold {
        let nsText = text as NSString
        let section = try #require(FoldRanges(text).folds.first { nsText.substring(with: $0.header) == "## A\n" })
        let hidden = nsText.range(of: "text a\n")
        return FoldRanges.Fold(kind: section.kind, header: section.header, body: hidden)
    }

    func moveTypedUnder(_ direction: BlockMoves.Direction, caretAfter prefix: String) throws -> (text: String, folds: [String], move: BlockMoves.Move) {
        let text = Self.typedUnder
        let fold = try Self.typedUnderFold(in: text)
        let caret = NSRange(location: (prefix as NSString).length, length: 0)
        let move = try #require(BlockMoves.move(direction, in: text, selection: caret, blocks: LivePreview.analyze(text).blocks, folded: [fold]))
        #expect(move.foldsBefore == [fold])
        let after = TextEdit.applying(move.change.edits, to: text) as NSString
        return (after as String, move.foldsAfter.map { after.substring(with: $0.header) + "/" + after.substring(with: $0.body) }, move)
    }

    /// The fold goes along with its heading and goes on hiding the line it hid, and the typed line stays in sight.
    @Test func aFoldSmallerThanItsSectionMovesAlong() throws {
        let moved = try moveTypedUnder(.down, caretAfter: "## A")
        #expect(moved.text == "## B\nb\n## A\nnew\ntext a\n## C\nc\n")
        #expect(moved.folds == ["## A\n/text a\n"])
    }

    /// The typed line moves on its own, and the fold goes on hiding the line it hid.
    @Test func aLineTypedUnderAFoldMovesOnItsOwn() throws {
        let up = try moveTypedUnder(.up, caretAfter: "## A\nnew")
        #expect(up.text == "new\n## A\ntext a\n## B\nb\n## C\nc\n")
        #expect(up.folds == ["## A\n/text a\n"])
        let down = try moveTypedUnder(.down, caretAfter: "## A\nnew")
        #expect(down.text == "## A\ntext a\nnew\n## B\nb\n## C\nc\n")
        #expect(down.folds == ["## A\n/text a\n"])
    }

    /// Undo and Redo bring the smaller fold back as it was, as for any other fold.
    @Test func aFoldSmallerThanItsSectionComesBackWithUndoAndRedo() throws {
        let text = Self.typedUnder
        let before = FoldState([try Self.typedUnderFold(in: text)])
        let move = try moveTypedUnder(.down, caretAfter: "## A").move
        var current = text
        var state = before
        let redo = Array(move.change.edits.reversed())
        let undo = BlockMovesTests.apply(redo, to: &current, folds: &state).reversed()
        state.restoring(move.foldsAfter, in: current)
        let after = state
        #expect(after.folds == move.foldsAfter)
        let moved = current

        _ = BlockMovesTests.apply(Array(undo), to: &current, folds: &state)
        #expect(current == text)
        state.restoring(move.foldsBefore, in: current)
        #expect(state == before, "after Undo")

        _ = BlockMovesTests.apply(redo, to: &current, folds: &state)
        #expect(current == moved)
        state.restoring(move.foldsAfter, in: current)
        #expect(state == after, "after Redo")
    }

    // MARK: Reading view

    /// Reading view hides every block of a folded list item but its first, a line that continues a nested item's
    /// paragraph without an indent included, so a moving line goes past the whole item instead.
    @Test func aLineGoesPastAFoldedItemRatherThanUnderIt() {
        let tests = BlockMovesTests()
        #expect(tests.move(.up, "- a\n  - a1\n\npara|\nend\n", folded: ["- a"]) == "para|\n- a\n  - a1\n\nend\n")
        #expect(tests.move(.up, "- x\n  - x1\n## B\npara|\n", folded: ["- x"]) == "para|\n- x\n  - x1\n## B\n")
        // A line that would stay under the folded item, after another item moves past it, stops the move.
        #expect(tests.move(.up, "# H\n- a\n  - a1\n- b|\n  - b1\npara\n\nend\n", folded: ["- a"]) == nil)
        #expect(tests.move(.up, "intro\n- A|\n  - A1\n- B", folded: ["- A"]) == nil)
    }

    /// Every move and copy leaves reading view hiding the lines the editor hid and showing every line it showed, with
    /// the folds the move reports. Each line holds its own word, so the words reading view shows tell which lines it
    /// shows. Reading view is worked out from `ReadingModel`, as it draws, rather than from `FoldRanges`, which the
    /// moves check themselves against. Where the two already disagree, as on a line that continues a folded item's
    /// text without an indent, a move may only bring a line into sight.
    @Test func readingViewHidesWhatTheEditorHid() throws {
        let notes = [
            "w0\n# w1\nw2\n# w3\nw4",
            "# w0\n## w1\nw2\n## w3\nw4\n# w5\n## w6\nw7",
            "# w0\nw1\n- w2\n  - w3\n- w4\n  - w5\nw6\n> [!faq]- w7\n> w8\n\n## w9\nw10",
            "- w0\n  - w1\n\nw2\nw3\n",
            "- w0\n  - w1\n## w2\nw3\n",
            "1. w0\n   - w1\n2. w2\n   - w3\n\n> [!note]- w4\n> w5\n> w6\nw7",
            "w0\n===\nw1\n# w2\nw3\n## w4\nw5",
            "- w0\n  w1\n  - w2\nw3\n- w4\n  - w5\n\n  w6\nw7",
        ]
        var checked = 0
        for note in notes {
            let all = FoldRanges(note).folds
            let text = note as NSString
            let lineCount = NoteLines.count(in: text)
            let starts = (0..<lineCount).compactMap { NoteLines.location(ofLine: $0, in: text) }
            let words = Self.words(in: note)
            for mask in 1..<(1 << all.count) {
                let folded = all.indices.filter { mask & (1 << $0) != 0 }.map { all[$0] }
                let shown = Self.shownWords(note, folds: folded)
                let hidden = words.subtracting(shown).intersection(folded.reduce(into: Set<String>()) { $0.formUnion(Self.words(in: text.substring(with: $1.body))) })
                let blocks = LivePreview.analyze(note).blocks
                // The caret, or two whole lines, outside what the editor hides.
                var selections = starts.map { NSRange(location: $0, length: 0) }
                selections += zip(starts, starts.dropFirst(2)).map { NSRange(location: $0, length: $1 - $0) }
                for selection in selections where !folded.contains(where: { NSLocationInRange(selection.location, $0.body) }) {
                    var results = [BlockMoves.Direction.up, .down].compactMap {
                        BlockMoves.move($0, in: note, selection: selection, blocks: blocks, folded: folded)
                    }
                    results += [BlockMoves.duplicate(in: note, selection: selection, blocks: blocks, folded: folded)].compactMap { $0 }
                    for result in results {
                        let after = TextEdit.applying(result.change.edits, to: note)
                        let shownAfter = Self.shownWords(after, folds: result.foldsAfter)
                        let context = "\(note.debugDescription) \(selection) → \(after.debugDescription) folded \(result.foldsAfter.map { (after as NSString).substring(with: $0.header) })"
                        #expect(shownAfter.isSuperset(of: shown), "\(context)")
                        #expect(shownAfter.isDisjoint(with: hidden), "\(context)")
                        checked += 1
                    }
                }
            }
        }
        #expect(checked > 1000)
    }

    /// The words that name lines, like `w12`.
    static func words(in text: String) -> Set<String> {
        Set(text.split(whereSeparator: { $0.isWhitespace }).map(String.init).filter { $0.wholeMatch(of: /w\d+/) != nil })
    }

    /// The words reading view shows of `note` with `folds` folded.
    static func shownWords(_ note: String, folds: [FoldRanges.Fold]) -> Set<String> {
        let folded = Set(NoteLines.lines(at: folds.map(\.header.location).sorted(), in: note as NSString))
        let (blocks, lines) = ReadingModel.blocksWithLines(for: note)
        let hidden = ReadingFolding.hiddenBlocks(blocks, lines: lines, folded: folded)
        var words = Set<String>()
        func add(_ runs: [InlineRun]) {
            // Only the lines' own words, since a move can turn a callout's first line into text.
            words.formUnion(Self.words(in: runs.plainText))
        }
        func visit(_ block: Block) {
            switch block {
            case .heading(_, let runs), .paragraph(let runs):
                add(runs)
            case .list(let list):
                for item in list.items {
                    let isFolded = item.line.map(folded.contains) ?? false
                    (isFolded ? Array(item.blocks.prefix(1)) : item.blocks).forEach(visit)
                }
            case .quote(let blocks):
                blocks.forEach(visit)
            case .callout(let callout):
                add(callout.title)
                if callout.fold == nil || !(callout.line.map(folded.contains) ?? false) {
                    callout.blocks.forEach(visit)
                }
            case .anchored(_, let block):
                visit(block)
            default:
                break
            }
        }
        for (index, block) in blocks.enumerated() where !hidden.contains(index) {
            visit(block)
        }
        return words
    }
}

private extension FoldState {
    /// Folds `folds` again, as the editor does after a move, Undo or Redo.
    mutating func restoring(_ folds: [Fold], in text: String) {
        refoldable(folds, of: FoldRanges(text), in: text as NSString).forEach { insert($0) }
    }
}
