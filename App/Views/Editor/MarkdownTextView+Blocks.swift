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
        guard canEditLines,
              let change = BlockMoves.duplicate(in: string, selection: selectedRange(), blocks: lineBlocks, folded: foldedLines),
              applyCommandEdits(change.edits, actionName: "Duplicate Line", selecting: change.selection) else {
            NSSound.beep()
            return
        }
        scrollRangeToVisible(change.selection)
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
        guard canEditLines,
              let move = BlockMoves.move(direction, in: string, selection: selectedRange(), blocks: lineBlocks, folded: foldedLines),
              applyCommandEdits(move.change.edits, actionName: actionName, selecting: move.change.selection) else {
            NSSound.beep()
            return
        }
        refold(headersAt: move.foldedHeaders)
        scrollRangeToVisible(move.change.selection)
    }
}
