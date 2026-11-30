import Foundation
import VaultKit

extension VaultModel {
    /// Where a note created from the quick switcher goes, as the vault's Obsidian settings say.
    var newNoteFolder: String {
        guard let root else { return "" }
        let openFile = selectedItem.flatMap { $0.kind == .folder ? nil : $0.path }
        return NewNoteLocation(vault: root).folder(currentFile: openFile, in: tree)
    }

    /// Creates an empty note named `name` in `newNoteFolder`, or in the folders the name gives, and opens it.
    func createNote(named name: NewNoteName) {
        guard let root else { return }
        let path = name.path(in: newNoteFolder)
        do {
            try NoteStore.createNote(at: root.appending(path: path))
        } catch CocoaError.fileWriteFileExists {
            // Created elsewhere in the meantime, so it only needs opening.
        } catch {
            errorMessage = "Couldn't create “\(name.name)”: \(error.localizedDescription)"
            return
        }

        reloadTree()
        mode = .editing
        // macOS volumes usually ignore case, so `projetos/Nova` lands in `Projetos`.
        let item = tree.item(atPath: path)
            ?? tree.allFiles.first { $0.path.caseInsensitiveCompare(path) == .orderedSame }
        if let item {
            reveal(item)
        }
    }
}
