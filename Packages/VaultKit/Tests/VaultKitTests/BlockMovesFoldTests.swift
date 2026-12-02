import Foundation
import Testing
@testable import VaultKit

/// How line moves treat folds that hide less than their section. Carets and selections are marked as in `BlockMovesTests`.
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
}

private extension FoldState {
    /// Folds `folds` again, as the editor does after a move, Undo or Redo.
    mutating func restoring(_ folds: [Fold], in text: String) {
        refoldable(folds, of: FoldRanges(text), in: text as NSString).forEach { insert($0) }
    }
}
