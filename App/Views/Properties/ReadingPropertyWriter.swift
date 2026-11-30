import Foundation
import VaultKit

/// Writes the properties panel's edits, and clicks on a task's box, into the note's text in reading view, each one a
/// step for Edit › Undo, as in the editor.
@MainActor
final class ReadingPropertyWriter {
    let note: NoteSession
    weak var undoManager: UndoManager?

    init(note: NoteSession, undoManager: UndoManager?) {
        self.note = note
        self.undoManager = undoManager
    }

    func write(_ edit: PropertyEdit) {
        guard let change = PropertyWriter.textEdit(for: edit, in: note.text) else { return }
        replace(change.range, with: change.replacement, actionName: edit.undoName)
    }

    /// Checks or unchecks the task on a zero-based line of the note.
    func toggleTask(atLine line: Int) {
        guard let change = EditingRules.toggleTask(in: note.text, line: line) else { return }
        replace(change.range, with: change.replacement, actionName: "Toggle Task")
    }

    /// Undo puts the old frontmatter back only while the note still holds the block this wrote, so it can't undo
    /// over a change that came from disk in the meantime.
    private func replace(_ range: NSRange, with replacement: String, actionName: String) {
        let text = note.text as NSString
        let previous = text.substring(with: range)
        note.text = text.replacingCharacters(in: range, with: replacement)
        let written = NSRange(location: range.location, length: (replacement as NSString).length)
        undoManager?.registerUndo(withTarget: self) { writer in
            let current = writer.note.text as NSString
            guard NSMaxRange(written) <= current.length, current.substring(with: written) == replacement else { return }
            writer.replace(written, with: previous, actionName: actionName)
        }
        undoManager?.setActionName(actionName)
    }
}
