import Foundation

extension NoteSession {
    /// Makes `edits` as one step for Edit › Undo: through the editor when one shows the note, and otherwise, as in
    /// reading view, on `undoManager`, which takes the step back only while the note holds the text it left.
    ///
    /// The undo manager doesn't keep the note alive, so the view showing the note calls `removeUndoSteps(from:)`
    /// when it goes away.
    public func edit(_ edits: [TextEdit], actionName: String, undoManager: UndoManager?) {
        guard editor == nil else {
            replace(edits, actionName: actionName)
            return
        }
        let before = text
        replace(edits, actionName: actionName)
        record(TextRevision(before: before, after: text), actionName: actionName, undoManager: undoManager)
    }

    /// Drops the steps `edit` left on `undoManager`. A step left there after the note closes would run on a
    /// note that no longer exists, and while it stays open, it would change text nobody sees.
    public func removeUndoSteps(from undoManager: UndoManager?) {
        undoManager?.removeAllActions(withTarget: self)
    }

    private func record(_ revision: TextRevision, actionName: String, undoManager: UndoManager?) {
        guard let undoManager else { return }
        undoManager.registerUndo(withTarget: self) { note in
            guard let undo = revision.reversed(from: note.text) else { return }
            note.text = undo.after
            note.record(undo, actionName: actionName, undoManager: undoManager)
        }
        undoManager.setActionName(actionName)
    }
}
