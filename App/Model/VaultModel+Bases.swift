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
        let grouping = column == nil ? nil : document.kanban?.grouping
        guard let path = makeNote(inViewOf: document, named: "Untitled", groupValue: column?.value, grouping: grouping) else { return }
        mode = .editing
        if let item = tree.item(atPath: path) {
            pendingFocus = item.path
            reveal(item)
        }
    }

    /// The table's New row: makes a note like the toolbar's New, named after today's date (`2026-12-02`, then
    /// `2026-12-02 1`), and leaves it closed. The table edits the new row's first cell once it shows. In a group, the
    /// note also gets the group's value, or goes in its folder.
    func addRow(to document: BaseDocument, inGroup value: BaseValue? = nil) {
        let grouping = value == nil ? nil : document.currentView?.groupBy.map { BaseKanban.grouping(of: $0.property) }
        let name = Date.now.formatted(.iso8601.year().month().day().dateSeparator(.dash))
        guard let path = makeNote(inViewOf: document, named: name, groupValue: value, grouping: grouping) else { return }
        document.rowToEdit = path
    }

    /// Writes the note the view's filters ask for, plus `groupValue` under `grouping`, and returns its vault path.
    private func makeNote(inViewOf document: BaseDocument, named name: String, groupValue: BaseValue?, grouping: BaseKanban.Grouping?) -> String? {
        guard let root, let base = document.base else { return nil }
        var template = base.newNote(forView: document.viewIndex)
        if let groupValue, let grouping {
            switch grouping {
            case .property(let key):
                template.properties.removeAll { $0.key == key }
                if let value = BaseKanban.propertyValue(for: groupValue, type: document.propertyType(of: key)) {
                    template.properties.append(.init(key: key, value: value))
                }
            case .folder:
                template.folder = BaseKanban.folder(for: groupValue) ?? template.folder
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
            return nil
        }
        let url: URL
        do {
            // A folder a filter names may not exist yet.
            try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
            url = try NoteStore.createNote(named: name, in: folderURL)
            let text = template.properties.reduce("") { PropertyWriter.setting($1.key, to: $1.value, in: $0) }
            if !text.isEmpty {
                try Data(text.utf8).write(to: url)
            }
        } catch {
            errorMessage = "Couldn't create the note: \(error.localizedDescription)"
            return nil
        }
        reloadTree()
        return folder.isEmpty ? url.lastPathComponent : "\(folder)/\(url.lastPathComponent)"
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

    /// Lets `document`'s Undo steps outlive its embed while the note stays on screen as it is. A view renamed from
    /// the embed rewrites the embed's own link, so another embed takes its place, and Undo still has to take back the
    /// rename with the link. Opening another note or switching modes drops the steps, as it drops the note's own.
    func keepUndoSteps(of document: BaseDocument) {
        document.keepsUndoStepsWhenClosed = true
        if !basesKeepingUndoSteps.contains(where: { $0 === document }) {
            basesKeepingUndoSteps.append(document)
        }
    }

    func dropKeptUndoSteps() {
        let documents = basesKeepingUndoSteps
        basesKeepingUndoSteps = []
        for document in documents {
            document.keepsUndoStepsWhenClosed = false
            document.removeUndoSteps()
        }
    }

    /// Points the links to view `oldName` of `base`, like `![[Guias.base#Pendentes]]`, at `newName`, as Obsidian does
    /// once a view is renamed: in every note, without asking. The open note changes in its editor right away, as a step
    /// for Edit › Undo, so an embed there never shows the old name as missing. The others change on disk. For Undo and
    /// Redo, `fromUndo` leaves out a note open in the editor, whose own step in the same group takes its links back.
    func updateLinks(toView oldName: String, of base: VaultItem, renamedTo newName: String, fromUndo: Bool = false) {
        let rewriter = ViewLinkRewriter(base: base, renaming: oldName, to: newName, resolver: resolver)
        let note = openNote
        if let note, !fromUndo || note.editor == nil, let rewrite = rewriter.rewrite(note.text, notePath: note.item.path) {
            note.replace(rewrite.edits, actionName: "Update Links")
        }
        Task {
            let entries = await index.currentEntries(for: tree.allFiles)
            var failed: [String] = []
            for entry in entries.values where entry.item.kind == .note && entry.item.path != note?.item.path
                && entry.metadata?.links.contains(where: { rewriter.names($0, from: entry.item.path) }) == true {
                do {
                    let snapshot = try NoteStore.load(entry.item.url)
                    if let rewrite = rewriter.rewrite(snapshot.text, notePath: entry.item.path) {
                        _ = try NoteStore.save(rewrite.text, to: entry.item.url, replacing: snapshot)
                    }
                } catch {
                    failed.append(entry.item.name)
                }
            }
            didWriteFile()
            if !failed.isEmpty {
                errorMessage = "The links to the view in these notes weren't updated, because they couldn't be saved: \(failed.sorted().map { "“\($0)”" }.joined(separator: ", "))."
            }
        }
    }
}
