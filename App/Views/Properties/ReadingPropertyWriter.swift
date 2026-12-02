import Foundation
import VaultKit

/// Writes the properties panel's edits, and clicks on a task's box, into the note's text in reading view, each one a
/// step for Edit › Undo, as in the editor.
@MainActor
final class ReadingPropertyWriter {
    let note: NoteSession
    weak var undoManager: UndoManager?
    /// The note's text as this writer's last change left it.
    private var written: String?

    init(note: NoteSession, undoManager: UndoManager?) {
        self.note = note
        self.undoManager = undoManager
    }

    func write(_ edit: PropertyEdit) {
        guard let change = PropertyWriter.textEdit(for: edit, in: note.text) else { return }
        record(TextRevision(change, in: note.text), actionName: edit.undoName)
    }

    /// Checks or unchecks the task on a zero-based line of the note.
    func toggleTask(atLine line: Int) {
        guard let change = EditingRules.toggleTask(in: note.text, line: line) else { return }
        record(TextRevision(change, in: note.text), actionName: "Toggle Task")
    }

    /// Makes the callout that starts on a zero-based line of the note one of `type`, as its Callout Type menu does.
    func setCalloutType(_ type: String, onLine line: Int) {
        guard let change = CalloutType.edit(setting: type, ofCalloutOnLine: line, in: note.text) else { return }
        record(TextRevision(change, in: note.text), actionName: "Change Callout Type")
    }

    /// Puts `new` in place of the code of the ```language block that holds `old`, as a base's toolbar does to its block.
    /// When several blocks hold it, the one nearest to zero-based `line`. Returns false when no block holds `old`
    /// anymore.
    func replaceCode(ofBlock language: String, nearLine line: Int, from old: String, to new: String, actionName: String) -> Bool {
        guard let block = LivePreview.renderedCodeBlock(holding: old, language: language, nearLine: line, in: note.text) else { return false }
        if let change = block.replacingCode(with: new, in: note.text as NSString) {
            record(TextRevision(change, in: note.text), actionName: actionName)
        }
        return true
    }

    /// Drops this writer's Undo steps once the note's text changes some other way, as a rename's link update or a
    /// reload from disk does, since none of them can apply anymore.
    func noteTextDidChange() {
        guard note.text != written else { return }
        undoManager?.removeAllActions(withTarget: self)
    }

    /// Undo takes the change back only while the note holds exactly the text the change left.
    private func record(_ revision: TextRevision, actionName: String) {
        note.text = revision.after
        written = revision.after
        undoManager?.registerUndo(withTarget: self) { writer in
            guard let undo = revision.reversed(from: writer.note.text) else { return }
            writer.record(undo, actionName: actionName)
        }
        undoManager?.setActionName(actionName)
    }
}
