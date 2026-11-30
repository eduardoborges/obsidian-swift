import AppKit
import VaultKit

extension NSTextView {
    /// Makes `edits` from outside the editor, like a link update after a rename, as one step the user can undo.
    /// Each goes through `shouldChangeText` and `didChangeText`, like typing, so the editor's delegate sees it.
    /// The selection stays with the text around it. Returns false, changing nothing, when the view doesn't show
    /// `base`, or holds a half-typed accent.
    func applyEdits(_ edits: [TextEdit], to base: String, actionName: String) -> Bool {
        guard string == base, !hasMarkedText() else { return false }
        let selection = selectedRanges.map(\.rangeValue)

        breakUndoCoalescing()
        undoManager?.beginUndoGrouping()
        // The last edit first, so the ranges before it still hold.
        for edit in edits.reversed() where shouldChangeText(in: edit.range, replacementString: edit.replacement) {
            textStorage?.replaceCharacters(in: edit.range, with: edit.replacement)
            didChangeText()
        }
        undoManager?.setActionName(actionName)
        undoManager?.endUndoGrouping()
        breakUndoCoalescing()

        let moved = selection.map { range in
            let start = TextEdit.location(range.location, after: edits)
            let end = TextEdit.location(NSMaxRange(range), after: edits)
            return NSValue(range: NSRange(location: start, length: max(end - start, 0)))
        }
        setSelectedRanges(moved, affinity: selectionAffinity, stillSelecting: false)
        return true
    }
}

extension VisualEditor.Coordinator: NoteTextEditor {}

extension MarkdownEditor.Coordinator: NoteTextEditor {
    func apply(_ edits: [TextEdit], to base: String, actionName: String) -> Bool {
        textView?.applyEdits(edits, to: base, actionName: actionName) ?? false
    }
}
