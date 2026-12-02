import Foundation
import Observation

/// A view that shows a note's text for editing. A change made elsewhere, like a link update after a rename, goes
/// through it, so the change lands on its undo stack and the caret stays with its text.
@MainActor
public protocol NoteTextEditor: AnyObject {
    /// Makes `edits`, which are in order, don't overlap and were made against `base`, as one change the user can
    /// undo. Returns false, changing nothing, when the editor doesn't show `base`.
    func apply(_ edits: [TextEdit], to base: String, actionName: String) -> Bool
    /// Whether the editor holds text it hasn't passed to the note yet, as a table cell being edited does.
    var hasPendingEdits: Bool { get }
    /// Passes that text to the note, as before a save.
    func commitPendingEdits()
}

extension NoteTextEditor {
    public var hasPendingEdits: Bool { false }
    public func commitPendingEdits() {}
}

/// The note being edited. Saves itself shortly after the last change.
@MainActor
@Observable
public final class NoteSession {
    /// Changes when the note's file moves, through `relocate(to:)`.
    public private(set) var item: VaultItem
    public private(set) var snapshot: NoteSnapshot
    /// The file changed on disk while there were unsaved edits here.
    public private(set) var hasConflict = false
    public private(set) var saveError: String?

    public var text: String {
        didSet {
            guard text != oldValue else { return }
            scheduleAutosave()
        }
    }

    /// Runs after each write to the note's file, or to a conflicted copy of it, so the vault index can catch up
    /// without waiting for the file system to report the change.
    @ObservationIgnored public var onSave: (() -> Void)?

    /// The editor showing the note, if one does.
    @ObservationIgnored public weak var editor: NoteTextEditor?

    /// The editor or reading view showing the note, which tells the history where in the note it is.
    @ObservationIgnored public weak var placeSource: NotePlaceSource?

    /// Set by the editor while it composes an accent or IME text it hasn't passed to `text` yet. A reload
    /// then would leave the composition built on the old text, and the editor would write that text back
    /// when the composition ends. So a reload waits until the editor has passed its text on.
    @ObservationIgnored public var isComposing = false {
        didSet {
            guard oldValue, !isComposing, reloadsAfterComposing else { return }
            reloadsAfterComposing = false
            reloadIfUntouched()
        }
    }

    @ObservationIgnored private var reloadsAfterComposing = false
    @ObservationIgnored private let autosaveDelay: Duration
    /// The save due after the pause. Tests wait on it, because when it runs depends on how busy the machine is.
    @ObservationIgnored private(set) var autosave: Task<Void, Never>?

    public init(item: VaultItem, autosaveDelay: Duration = .seconds(1)) throws {
        let snapshot = try NoteStore.load(item.url)
        self.item = item
        self.snapshot = snapshot
        self.autosaveDelay = autosaveDelay
        text = snapshot.text
    }

    public var isDirty: Bool { text != snapshot.text }

    /// Changes the text with `edits`, which are in order, don't overlap and were made against `text`. The editor
    /// showing the note makes them as one step the user can undo. Setting `text` would have it load the note
    /// anew, which clears its undo steps and puts the caret at the top.
    public func replace(_ edits: [TextEdit], actionName: String) {
        let result = TextEdit.applying(edits, to: text)
        if let editor, editor.apply(edits, to: text, actionName: actionName), text == result {
            return
        }
        text = result
    }

    /// Follows the note's file to where a rename or move put it. Edits not saved yet stay, and the next save
    /// writes them there, still checking that the file holds what was loaded.
    public func relocate(to item: VaultItem) {
        self.item = item
    }

    /// Saves the note, with the text its editor hasn't passed on yet, as File › Save, quitting and closing do.
    public func saveIfNeeded() {
        editor?.commitPendingEdits()
        save()
    }

    /// The autosave leaves text the editor holds alone, so a cell being typed in isn't written halfway.
    private func save() {
        autosave?.cancel()
        guard isDirty, !hasConflict else { return }
        do {
            snapshot = try NoteStore.save(text, to: item.url, replacing: snapshot)
            saveError = nil
            onSave?()
        } catch NoteStoreError.changedOnDisk {
            hasConflict = true
        } catch {
            saveError = error.localizedDescription
        }
    }

    /// Call before leaving the note. Edits that can't be saved in place (after a conflict, a deleted
    /// file or a write error) go to a "conflicted copy" next to it, so they are never lost.
    /// Returns the copy's URL when it writes one.
    @discardableResult
    public func close() -> URL? {
        saveIfNeeded()
        guard isDirty else { return nil }
        let copy = try? NoteStore.writeConflictedCopy(of: item.url, text: text)
        if copy != nil {
            snapshot = NoteSnapshot(text: text, data: Data(text.utf8))
            onSave?()
        }
        return copy
    }

    /// Resolves a conflict by dropping the edits made here.
    public func useVersionOnDisk() {
        guard let fresh = try? NoteStore.load(item.url) else { return }
        snapshot = fresh
        text = fresh.text
        hasConflict = false
    }

    /// Resolves a conflict by writing the edits made here over the file.
    public func keepMyVersion() {
        do {
            snapshot = try NoteStore.overwrite(text, at: item.url)
            hasConflict = false
            onSave?()
        } catch {
            saveError = error.localizedDescription
        }
    }

    /// Picks up a change made elsewhere, unless there are edits here that it would throw away.
    public func reloadIfUntouched() {
        guard !isComposing else {
            reloadsAfterComposing = true
            return
        }
        // Text the editor holds counts as an edit, as typing in the note does.
        guard !isDirty, editor?.hasPendingEdits != true, let fresh = try? NoteStore.load(item.url), fresh != snapshot else { return }
        snapshot = fresh
        text = fresh.text
    }

    private func scheduleAutosave() {
        autosave?.cancel()
        autosave = Task { [weak self, autosaveDelay] in
            try? await Task.sleep(for: autosaveDelay)
            guard !Task.isCancelled else { return }
            self?.save()
        }
    }
}

extension NoteStore {
    /// Writes `Name (conflicted copy).md` beside the note, numbered when that name is taken. A `.base` file's copy
    /// keeps `.base`, so it still reads as a base.
    public static func writeConflictedCopy(of url: URL, text: String) throws -> URL {
        let folder = url.deletingLastPathComponent()
        let name = url.deletingPathExtension().lastPathComponent
        let fileExtension = url.pathExtension.isEmpty ? "md" : url.pathExtension
        var candidate = folder.appending(path: "\(name) (conflicted copy).\(fileExtension)")
        var counter = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = folder.appending(path: "\(name) (conflicted copy \(counter)).\(fileExtension)")
            counter += 1
        }
        try Data(text.utf8).write(to: candidate, options: .withoutOverwriting)
        return candidate
    }

    /// Creates an empty `Untitled.md`, or `Untitled 1.md` and so on when the name is taken.
    public static func createUntitledNote(in folder: URL) throws -> URL {
        try createNote(named: "Untitled", in: folder)
    }

    /// Creates an empty note called `baseName`, or `baseName 1` and so on when the name is taken.
    public static func createNote(named baseName: String, in folder: URL) throws -> URL {
        var name = "\(baseName).md"
        var counter = 1
        while FileManager.default.fileExists(atPath: folder.appending(path: name).path) {
            name = "\(baseName) \(counter).md"
            counter += 1
        }
        let url = folder.appending(path: name)
        try Data().write(to: url, options: .withoutOverwriting)
        return url
    }
}

extension TextEdit {
    /// `text` with `edits` made, which are in order and don't overlap.
    static func applying(_ edits: [TextEdit], to text: String) -> String {
        let result = NSMutableString(string: text)
        for edit in edits.reversed() {
            result.replaceCharacters(in: edit.range, with: edit.replacement)
        }
        return result as String
    }

    /// Where `location` is once `edits`, which are in order and don't overlap, are made: it moves with the text
    /// around it, and from inside an edited range to the end of the new text.
    public static func location(_ location: Int, after edits: [TextEdit]) -> Int {
        var shift = 0
        for edit in edits where edit.range.location < location {
            let newLength = (edit.replacement as NSString).length
            guard NSMaxRange(edit.range) <= location else {
                return edit.range.location + shift + newLength
            }
            shift += newLength - edit.range.length
        }
        return location + shift
    }
}
