import Foundation
import Testing
@testable import VaultKit

@MainActor
@Suite struct NoteSessionTests {
    let vault: URL
    let item: VaultItem

    init() throws {
        vault = try copyOfSampleVault()
        item = try #require(try VaultScanner.scan(vault).item(atPath: "Projetos/Roteiro do app.md"))
    }

    private func disk() throws -> String {
        try String(contentsOf: item.url, encoding: .utf8)
    }

    // MARK: Edits from elsewhere

    private static let firstCharacter = [TextEdit(range: NSRange(location: 0, length: 1), replacement: "X", caret: nil)]

    private func replacingFirstCharacter(of text: String) -> String {
        (text as NSString).replacingCharacters(in: NSRange(location: 0, length: 1), with: "X")
    }

    @Test func editsGoThroughTheEditorShowingTheNote() throws {
        let session = try NoteSession(item: item)
        let editor = FakeEditor(session: session)
        session.editor = editor
        let original = session.text

        session.replace(Self.firstCharacter, actionName: "Update Links")
        #expect(editor.received == [Self.firstCharacter])
        #expect(session.text == replacingFirstCharacter(of: original))
    }

    @Test func editsChangeTheTextWhenNoEditorTakesThem() throws {
        let session = try NoteSession(item: item)
        let original = session.text
        session.replace(Self.firstCharacter, actionName: "Update Links")
        #expect(session.text == replacingFirstCharacter(of: original))

        // An editor that shows other text turns them down.
        let editor = FakeEditor(session: session)
        editor.accepts = false
        session.editor = editor
        session.replace(Self.firstCharacter, actionName: "Update Links")
        #expect(editor.received.isEmpty)
        #expect(session.text.hasPrefix("X"))
    }

    @Test func aLocationMovesWithTheTextAroundIt() {
        // "a [[Treino]] b [[Treino]] c" with both targets renamed to "Força".
        let edits = [
            TextEdit(range: NSRange(location: 4, length: 6), replacement: "Força", caret: nil),
            TextEdit(range: NSRange(location: 17, length: 6), replacement: "Força", caret: nil),
        ]
        #expect(TextEdit.location(0, after: edits) == 0)
        #expect(TextEdit.location(4, after: edits) == 4)
        // Inside the first target, then just past it.
        #expect(TextEdit.location(7, after: edits) == 9)
        #expect(TextEdit.location(10, after: edits) == 9)
        #expect(TextEdit.location(15, after: edits) == 14)
        #expect(TextEdit.location(20, after: edits) == 21)
        #expect(TextEdit.location(27, after: edits) == 25)
    }

    @Test func autosavesAfterTypingStops() async throws {
        let session = try NoteSession(item: item, autosaveDelay: .milliseconds(20))
        session.text += "\nLinha nova"
        #expect(try disk() != session.text)

        await session.autosave?.value
        #expect(try disk() == session.text)
        #expect(!session.isDirty)
    }

    // MARK: Text the editor holds

    /// A table cell being edited holds its text until it moves on, and File › Save, quitting or closing the note
    /// save that text too.
    @Test func savingTakesTheTextTheEditorHolds() throws {
        let session = try NoteSession(item: item)
        let editor = FakeEditor(session: session)
        session.editor = editor
        editor.pending = " na célula"
        session.saveIfNeeded()
        #expect(editor.pending == nil)
        #expect(try disk().hasSuffix(" na célula"))

        editor.pending = " ao fechar"
        #expect(session.close() == nil)
        #expect(try disk().hasSuffix(" na célula ao fechar"))
    }

    /// The autosave runs while you type, so it leaves a cell's text where it is.
    @Test func theAutosaveLeavesTheTextTheEditorHolds() async throws {
        let session = try NoteSession(item: item, autosaveDelay: .milliseconds(20))
        let editor = FakeEditor(session: session)
        session.editor = editor
        session.text += " digitado"
        editor.pending = " na célula"
        await session.autosave?.value
        #expect(try disk().hasSuffix(" digitado"))
        #expect(editor.pending == " na célula")
    }

    /// Text the editor holds is an edit, so a change on disk doesn't replace the note under it.
    @Test func aReloadWaitsForTheTextTheEditorHolds() throws {
        let session = try NoteSession(item: item)
        let before = session.text
        let editor = FakeEditor(session: session)
        session.editor = editor
        editor.pending = " na célula"
        try Data("escrito no Obsidian".utf8).write(to: item.url)

        session.reloadIfUntouched()
        #expect(session.text == before)

        session.saveIfNeeded()
        #expect(session.hasConflict)
        #expect(try disk() == "escrito no Obsidian")
    }

    @Test func reportsEachWrite() throws {
        let session = try NoteSession(item: item)
        var saves = 0
        session.onSave = { saves += 1 }

        session.saveIfNeeded()
        #expect(saves == 0)
        session.text += " editado"
        session.saveIfNeeded()
        #expect(saves == 1)

        session.text += " de novo"
        try Data("escrito no Obsidian".utf8).write(to: item.url)
        session.saveIfNeeded()
        #expect(saves == 1)
        session.keepMyVersion()
        #expect(saves == 2)
    }

    @Test func doesNotTouchTheFileWithoutEdits() throws {
        let before = try Data(contentsOf: item.url)
        let session = try NoteSession(item: item)
        session.saveIfNeeded()
        #expect(try Data(contentsOf: item.url) == before)
    }

    @Test func flagsAConflictInsteadOfOverwriting() throws {
        let session = try NoteSession(item: item)
        session.text += " minha edição"
        try Data("escrito no Obsidian".utf8).write(to: item.url)

        session.saveIfNeeded()

        #expect(session.hasConflict)
        #expect(try disk() == "escrito no Obsidian")
    }

    @Test func resolvesAConflictWithTheDiskVersion() throws {
        let session = try NoteSession(item: item)
        session.text += " minha edição"
        try Data("escrito no Obsidian".utf8).write(to: item.url)
        session.saveIfNeeded()

        session.useVersionOnDisk()

        #expect(!session.hasConflict)
        #expect(session.text == "escrito no Obsidian")
        #expect(!session.isDirty)
    }

    @Test func resolvesAConflictKeepingMyVersion() throws {
        let session = try NoteSession(item: item)
        session.text = "minha versão"
        try Data("escrito no Obsidian".utf8).write(to: item.url)
        session.saveIfNeeded()

        session.keepMyVersion()

        #expect(!session.hasConflict)
        #expect(try disk() == "minha versão")
    }

    @Test func reloadsOutsideChangesWhenClean() throws {
        let session = try NoteSession(item: item)
        try Data("escrito no Obsidian".utf8).write(to: item.url)

        session.reloadIfUntouched()

        #expect(session.text == "escrito no Obsidian")
    }

    @Test func keepsLocalEditsWhenReloading() throws {
        let session = try NoteSession(item: item)
        session.text = "minha versão"
        try Data("escrito no Obsidian".utf8).write(to: item.url)

        session.reloadIfUntouched()

        #expect(session.text == "minha versão")
    }

    @Test func doesNotReloadUnderAComposition() throws {
        let session = try NoteSession(item: item)
        let before = session.text
        session.isComposing = true
        try Data("escrito no Obsidian".utf8).write(to: item.url)

        session.reloadIfUntouched()
        #expect(session.text == before)

        // The editor passes on the accent it composed over the text it had, then the composition ends.
        session.text = before + "é"
        session.isComposing = false
        session.saveIfNeeded()

        #expect(session.hasConflict)
        #expect(try disk() == "escrito no Obsidian")
    }

    @Test func reloadsWhenACompositionEndsWithoutEdits() throws {
        let session = try NoteSession(item: item)
        session.isComposing = true
        try Data("escrito no Obsidian".utf8).write(to: item.url)
        session.reloadIfUntouched()

        session.isComposing = false

        #expect(session.text == "escrito no Obsidian")
    }

    @Test func closingWithAConflictKeepsTheEditsInACopy() throws {
        let session = try NoteSession(item: item)
        session.text = "minha versão"
        try Data("escrito no Obsidian".utf8).write(to: item.url)

        let copy = try #require(session.close())

        #expect(copy.lastPathComponent == "Roteiro do app (conflicted copy).md")
        #expect(try String(contentsOf: copy, encoding: .utf8) == "minha versão")
        #expect(try disk() == "escrito no Obsidian")
    }

    /// The base source edits a `.base` file through a session too, and its copy stays a base.
    @Test func closingABaseWithAConflictKeepsTheEditsInABaseCopy() throws {
        let base = try #require(try VaultScanner.scan(vault).item(atPath: "Leituras.base"))
        let session = try NoteSession(item: base)
        session.text += "# minha versão\n"
        try Data("views: []\n".utf8).write(to: base.url)
        session.saveIfNeeded()
        #expect(session.hasConflict)

        let copy = try #require(session.close())

        #expect(copy.lastPathComponent == "Leituras (conflicted copy).base")
        #expect(try String(contentsOf: copy, encoding: .utf8) == session.text)
    }

    @Test func closingADeletedNoteKeepsTheEditsInACopy() throws {
        let session = try NoteSession(item: item)
        session.text = "minha versão"
        try FileManager.default.removeItem(at: item.url)

        let copy = try #require(session.close())

        #expect(try String(contentsOf: copy, encoding: .utf8) == "minha versão")
    }

    @Test func closingCleanlyWritesNoCopy() throws {
        let session = try NoteSession(item: item)
        session.text += " editado"

        #expect(session.close() == nil)
        #expect(try disk() == session.text)
    }

    @Test func followsItsFileToANewName() throws {
        let session = try NoteSession(item: item)
        session.text += "\nAinda não salvo"
        let path = try FileOperations.rename(item, to: "Plano do app", inVault: vault)
        session.relocate(to: try #require(try VaultScanner.scan(vault).item(atPath: path)))

        session.saveIfNeeded()
        #expect(!session.hasConflict)
        #expect(try String(contentsOf: vault.appending(path: path), encoding: .utf8) == session.text)
        #expect(!FileManager.default.fileExists(atPath: item.url.path(percentEncoded: false)))
    }

    @Test func numbersConflictedCopies() throws {
        let first = try NoteStore.writeConflictedCopy(of: item.url, text: "a")
        let second = try NoteStore.writeConflictedCopy(of: item.url, text: "b")
        #expect(first.lastPathComponent == "Roteiro do app (conflicted copy).md")
        #expect(second.lastPathComponent == "Roteiro do app (conflicted copy 2).md")
    }

    @Test func createsUntitledNotesWithoutClobbering() throws {
        let folder = vault.appending(path: "Projetos")
        let first = try NoteStore.createUntitledNote(in: folder)
        let second = try NoteStore.createUntitledNote(in: folder)

        #expect(first.lastPathComponent == "Untitled.md")
        #expect(second.lastPathComponent == "Untitled 1.md")
        #expect(try Data(contentsOf: first).isEmpty)
    }

    @Test func createsNamedNotesWithoutClobbering() throws {
        let folder = vault.appending(path: "Projetos")
        let first = try NoteStore.createNote(named: "2026-12-02", in: folder)
        let second = try NoteStore.createNote(named: "2026-12-02", in: folder)

        #expect(first.lastPathComponent == "2026-12-02.md")
        #expect(second.lastPathComponent == "2026-12-02 1.md")
    }
}

/// Stands in for the editor: makes the edits in the text it shows, which passes them on to the note the way
/// typing does.
@MainActor
private final class FakeEditor: NoteTextEditor {
    let session: NoteSession
    var accepts = true
    private(set) var received: [[TextEdit]] = []

    init(session: NoteSession) {
        self.session = session
    }

    func apply(_ edits: [TextEdit], to base: String, actionName: String) -> Bool {
        guard accepts, session.text == base else { return false }
        received.append(edits)
        session.text = TextEdit.applying(edits, to: base)
        return true
    }

    /// Text typed somewhere the note doesn't have yet, which goes at its end.
    var pending: String?

    var hasPendingEdits: Bool { pending != nil }

    func commitPendingEdits() {
        guard let pending else { return }
        session.text += pending
        self.pending = nil
    }
}
