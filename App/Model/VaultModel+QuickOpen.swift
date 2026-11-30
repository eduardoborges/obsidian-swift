import Foundation
import VaultKit

extension VaultModel {
    /// Where a note created from the quick switcher goes, as the vault's Obsidian settings say.
    var newNoteFolder: String {
        guard let root else { return "" }
        let openFile = selectedItem.flatMap { $0.kind == .folder ? nil : $0.path }
        return NewNoteLocation(vault: root).folder(currentFile: openFile, in: tree)
    }

    /// Opens a file picked in the quick switcher. Its view takes the keyboard, so typing or scrolling goes on
    /// there.
    func openFromQuickOpen(_ item: VaultItem) {
        pendingFocus = item.path
        reveal(item)
    }

    /// Creates an empty note named `name` in `newNoteFolder`, or in the folders the name gives, and opens it.
    func createNote(named name: NewNoteName) {
        createNote(atPath: name.path(in: newNoteFolder), named: name.name)
    }

    /// Creates an empty note at `path`, and the folders it needs, and opens it for editing. `name` is for an error.
    func createNote(atPath path: String, named name: String) {
        guard let root else { return }
        let url = root.appending(path: path)
        do {
            try NoteStore.createNote(at: url)
        } catch CocoaError.fileWriteFileExists where FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) {
            // Created elsewhere in the meantime, so it only needs opening. A folder in the name that is really
            // a file throws the same error, but leaves no note behind.
        } catch {
            errorMessage = "Couldn't create “\(name)”: \(error.localizedDescription)"
            return
        }

        reloadTree()
        mode = .editing
        // macOS volumes usually ignore case, so `projetos/Nova` lands in `Projetos`.
        let item = tree.item(atPath: path)
            ?? tree.allFiles.first { $0.path.caseInsensitiveCompare(path) == .orderedSame }
        if let item {
            pendingFocus = item.path
            reveal(item)
        }
    }
}
