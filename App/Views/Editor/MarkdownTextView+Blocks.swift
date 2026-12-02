import AppKit
import VaultKit

/// Edit › Move Line Up, Move Line Down and Duplicate Line (see `BlockMoves`).
extension MarkdownTextView {
    @objc func moveLinesUp(_ sender: Any?) {
        moveLines(.up, actionName: "Move Line Up")
    }

    @objc func moveLinesDown(_ sender: Any?) {
        moveLines(.down, actionName: "Move Line Down")
    }

    @objc func duplicateLines(_ sender: Any?) {
        let text = string
        guard canEditLines,
              let copy = BlockMoves.duplicate(in: text, selection: selectedRange(), blocks: lineBlocks, folded: foldedLines, kept: keptFolds),
              apply(copy, to: text, actionName: "Duplicate Line") else {
            NSSound.beep()
            return
        }
        scrollRangeToVisible(copy.change.selection)
    }

    /// The note's blocks, for the code blocks, tables and frontmatter that move whole.
    private var lineBlocks: [LivePreview.Block] {
        LivePreview.analyze(string).blocks
    }

    /// Off while another window, like Settings, is key, even though the editor still has the keyboard in its own
    /// window.
    private var canEditLines: Bool {
        let otherWindowIsKey = NSApp.keyWindow.map { $0 !== window } ?? false
        return isNoteEditor && window?.firstResponder === self && !otherWindowIsKey && isEditable && !hasMarkedText()
    }

    private func moveLines(_ direction: BlockMoves.Direction, actionName: String) {
        let text = string
        guard canEditLines,
              let move = BlockMoves.move(direction, in: text, selection: selectedRange(), blocks: lineBlocks, folded: foldedLines, kept: keptFolds),
              apply(move, to: text, actionName: actionName) else {
            NSSound.beep()
            return
        }
        scrollRangeToVisible(move.change.selection)
    }

    /// Makes the move or the copy as one Undo step and folds its folds again where their lines went, copies
    /// included. Undo and Redo fold them again as they were before and after it, since putting their lines back
    /// unfolds them.
    private func apply(_ move: BlockMoves.Move, to base: String, actionName: String) -> Bool {
        // An edit that can't go through would leave an Undo step that only folds.
        guard canApplyEdits(to: base) else { return false }
        guard !move.foldsBefore.isEmpty else {
            return applyCommandEdits(move.change.edits, actionName: actionName, selecting: move.change.selection)
        }
        undoManager?.beginUndoGrouping()
        defer { undoManager?.endUndoGrouping() }
        // Undo runs the group backwards, so this one runs after the text is back.
        registerFolds(move.foldsBefore, on: .undo)
        guard applyCommandEdits(move.change.edits, actionName: actionName, selecting: move.change.selection) else { return false }
        restoreFolds(move.foldsAfter)
        registerFolds(move.foldsAfter, on: .redo)
        undoManager?.setActionName(actionName)
        return true
    }

    /// Folds `folds` again each time the open undo group is undone (or redone, with `.redo`).
    private func registerFolds(_ folds: [FoldRanges.Fold], on direction: UndoDirection) {
        undoManager?.registerUndo(withTarget: self) { textView in
            textView.registerFolds(folds, on: direction)
            guard textView.undoManager?.isRedoing == (direction == .redo) else { return }
            textView.restoreFolds(folds)
        }
    }
}
