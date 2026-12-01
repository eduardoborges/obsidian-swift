import AppKit
import VaultKit

extension VaultModel {
    /// Base › Insert New Base: creates `Untitled.base` where Obsidian's settings put new notes and embeds it at the
    /// caret, on a line of its own, as Obsidian's command does. The embed goes into `editor`, the one with the caret,
    /// and Undo takes it out like typing. False when nothing went in.
    @discardableResult
    func insertNewBase(into editor: NSTextView? = NSApp.keyWindow?.firstResponder as? NSTextView) -> Bool {
        // Without an editor to take the embed, the new file would be left over in the vault.
        guard let root, let note = openNote, let editor, editor.isEditable, !editor.isFieldEditor else {
            NSSound.beep()
            return false
        }
        let folder = NewNoteLocation(vault: root).folder(currentFile: note.item.path, in: tree)
        let created: URL
        do {
            created = try BaseFile.createUntitled(in: folder.isEmpty ? root : root.appending(path: folder))
        } catch {
            errorMessage = "Couldn't create the base: \(error.localizedDescription)"
            return false
        }
        reloadTree()
        guard let base = tree.item(atPath: folder.isEmpty ? created.lastPathComponent : "\(folder)/\(created.lastPathComponent)") else { return false }
        let link = LinkFormatter(resolver: resolver, settings: VaultConfig(vault: root).app).link(to: base, from: note.item.path, isEmbed: true)
        let text = BaseFile.embedInsertion(link, at: editor.selectedRange().location, in: editor.string as NSString)
        editor.insertText(text, replacementRange: editor.selectedRange())
        return true
    }

    /// The base toolbar's New: creates `Untitled.md` with the folder and properties the view's filters ask for,
    /// so it shows in the view, and opens it for editing. Without a folder filter, the note goes where
    /// Obsidian's settings put new notes. A kanban `column`'s + also gives the note the column's value, or puts it in
    /// the column's folder, as Obsidian does.
    func createNote(inViewOf document: BaseDocument, column: BaseKanban.Column? = nil) {
        guard let root, let base = document.base else { return }
        var template = base.newNote(forView: document.viewIndex)
        if let column, let grouping = document.kanban?.grouping {
            switch grouping {
            case .property(let key):
                template.properties.removeAll { $0.key == key }
                if let value = BaseKanban.propertyValue(for: column.value, type: document.propertyType(of: key)) {
                    template.properties.append(.init(key: key, value: value))
                }
            case .folder:
                template.folder = BaseKanban.folder(for: column.value) ?? template.folder
            case .none, .readOnly:
                break
            }
        }
        let folder = template.folder ?? NewNoteLocation(vault: root).folder(currentFile: document.item.path, in: tree)
        let folderURL = folder.isEmpty ? root : root.appending(path: folder)
        let rootPath = root.standardizedFileURL.path(percentEncoded: false)
        let folderPath = folderURL.standardizedFileURL.path(percentEncoded: false)
        guard folderPath == rootPath || folderPath.hasPrefix(rootPath.hasSuffix("/") ? rootPath : rootPath + "/") else {
            errorMessage = "Couldn't create the note: “\(folder)” isn't a folder in this vault."
            return
        }
        let url: URL
        do {
            // A folder a filter names may not exist yet.
            try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
            url = try NoteStore.createUntitledNote(in: folderURL)
            let text = template.properties.reduce("") { PropertyWriter.setting($1.key, to: $1.value, in: $0) }
            if !text.isEmpty {
                try Data(text.utf8).write(to: url)
            }
        } catch {
            errorMessage = "Couldn't create the note: \(error.localizedDescription)"
            return
        }
        reloadTree()
        mode = .editing
        let path = folder.isEmpty ? url.lastPathComponent : "\(folder)/\(url.lastPathComponent)"
        if let item = tree.item(atPath: path) {
            pendingFocus = item.path
            reveal(item)
        }
    }

    /// Saves what's typed in the base source. False when it couldn't be saved, after a conflict or a failed write.
    @discardableResult
    func saveBaseSource() -> Bool {
        guard let session = openBase?.sourceSession else { return true }
        session.saveIfNeeded()
        return !session.isDirty
    }

    /// Closes the base source, as leaving a note does: what was typed is saved, or kept in a conflicted copy, and
    /// the alert says where.
    func closeBaseSource() {
        guard let base = openBase, let copy = base.closeSource() else { return }
        reloadTree()
        errorMessage = "Your edits to “\(base.item.name)” couldn't be saved to the file, so they were kept in “\(copy.lastPathComponent)”."
    }

    /// Opens a base on the view named `view`, as `![[Guias.base#Pagos]]` names it, or on its first view.
    func open(_ base: VaultItem, onView view: String?) {
        open(base, at: nil)
        guard let view, let document = openBase, document.item.path == base.path else { return }
        document.showView(named: view)
    }
}
