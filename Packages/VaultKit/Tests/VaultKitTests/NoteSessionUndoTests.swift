import Foundation
import Testing
@testable import VaultKit

/// Edits made with no editor showing the note, as from the Outline pane over reading view.
@MainActor
@Suite struct NoteSessionUndoTests {
    let item: VaultItem
    let undoManager = UndoManager()

    init() throws {
        let vault = try copyOfSampleVault()
        item = try #require(try VaultScanner.scan(vault).item(atPath: "Projetos/Roteiro do app.md"))
        // No run loop here to close groups after each event.
        undoManager.groupsByEvent = false
    }

    private func edit(_ session: NoteSession) {
        undoManager.beginUndoGrouping()
        session.edit([TextEdit(range: NSRange(location: 0, length: 0), replacement: "X")], actionName: "Move Section", undoManager: undoManager)
        undoManager.endUndoGrouping()
    }

    @Test func undoesAndRedoesAnEdit() throws {
        let session = try NoteSession(item: item)
        let original = session.text
        edit(session)
        #expect(session.text == "X" + original)
        #expect(undoManager.undoActionName == "Move Section")

        undoManager.undo()
        #expect(session.text == original)
        undoManager.redo()
        #expect(session.text == "X" + original)
    }

    @Test func leavesNoStepBehindOnceTheNoteStopsShowing() throws {
        do {
            let session = try NoteSession(item: item)
            edit(session)
            #expect(undoManager.canUndo)
            session.removeUndoSteps(from: undoManager)
        }
        // The session is gone, so a step left behind would run on freed memory.
        #expect(!undoManager.canUndo)
    }

    @Test func doesNothingWhenTheNoteChangedSomeOtherWay() throws {
        let session = try NoteSession(item: item)
        edit(session)
        session.text += "\nTyped"
        let typed = session.text
        undoManager.undo()
        #expect(session.text == typed)
    }
}
