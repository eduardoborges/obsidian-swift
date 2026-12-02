import AppKit
import VaultKit

extension NSTextView {
    /// Makes `edits` from outside the editor, like a link update after a rename, as one step the user can undo.
    /// Each goes through `shouldChangeText` and `didChangeText`, like typing, so the editor's delegate sees it.
    /// The selection stays with the text around it, or becomes `newSelection`. Returns false, changing nothing,
    /// when the view doesn't show `base`, or holds a half-typed accent.
    func applyEdits(_ edits: [TextEdit], to base: String, actionName: String, selecting newSelection: [NSRange]? = nil) -> Bool {
        guard canApplyEdits(to: base) else { return false }
        let selection = selectedRanges.map(\.rangeValue)
        let moved = newSelection ?? selection.map { range in
            let start = TextEdit.location(range.location, after: edits)
            let end = TextEdit.location(NSMaxRange(range), after: edits)
            return NSRange(location: start, length: max(end - start, 0))
        }

        breakUndoCoalescing()
        undoManager?.beginUndoGrouping()
        // Undo replays the group backwards, so this runs after the text view has selected the text it put back.
        registerSelection(selection, on: .undo)
        // The last edit first, so the ranges before it still hold.
        for edit in edits.reversed() where shouldChangeText(in: edit.range, replacementString: edit.replacement) {
            textStorage?.replaceCharacters(in: edit.range, with: edit.replacement)
            didChangeText()
        }
        registerSelection(moved, on: .redo)
        undoManager?.setActionName(actionName)
        undoManager?.endUndoGrouping()
        breakUndoCoalescing()

        setSelectedRanges(moved.map { NSValue(range: $0) }, affinity: selectionAffinity, stillSelecting: false)
        return true
    }

    /// Whether `applyEdits` would make edits worked out on `base`.
    func canApplyEdits(to base: String) -> Bool {
        string == base && !hasMarkedText()
    }

    enum UndoDirection {
        case undo, redo
    }

    /// Puts `ranges` back as the selection each time the open undo group is undone (or redone, with `.redo`).
    /// Otherwise the text view leaves selected whatever text its own undo restored.
    func registerSelection(_ ranges: [NSRange], on direction: UndoDirection) {
        undoManager?.registerUndo(withTarget: self) { textView in
            textView.registerSelection(ranges, on: direction)
            guard textView.undoManager?.isRedoing == (direction == .redo) else { return }
            let length = (textView.string as NSString).length
            let valid = ranges.filter { NSMaxRange($0) <= length }
            guard !valid.isEmpty else { return }
            textView.setSelectedRanges(valid.map { NSValue(range: $0) }, affinity: .downstream, stillSelecting: false)
        }
    }
}

extension VisualEditor.Coordinator: NoteTextEditor {}

extension MarkdownEditor.Coordinator: NoteTextEditor {
    func apply(_ edits: [TextEdit], to base: String, actionName: String) -> Bool {
        textView?.applyEdits(edits, to: base, actionName: actionName) ?? false
    }
}
