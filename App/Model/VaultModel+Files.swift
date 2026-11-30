import CoreTransferable
import Foundation
import VaultKit

/// A deletion waiting for the user to confirm it, with where the vault's setting sends the item.
struct PendingDeletion {
    let item: VaultItem
    let trashOption: AppSettings.TrashOption
}

/// Links that a rename or move broke, planned and waiting for the user's answer.
struct PendingLinkUpdate {
    let update: LinkUpdate
    /// The note open in the editor when the file moved, if its own links need changing, and its path before the
    /// move. It changes in the editor rather than on disk.
    let note: NoteSession?
    let noteOldPath: String?
    let fileCount: Int
    let linkCount: Int
    /// What moved, for the alert: “Treino” is now “Força”.
    let summary: String
}

extension VaultModel {
    // MARK: Rename and move

    /// Renames `item`, keeping its extension, and updates the links to it.
    func rename(_ item: VaultItem, to name: String) async {
        guard let root else { return }
        await relocate(item, action: "rename") { try FileOperations.rename(item, to: name, inVault: root) }
    }

    /// Moves `item` into the folder at `folder`, `""` for the vault folder, and updates the links to it.
    func move(_ item: VaultItem, toFolder folder: String) async {
        guard let root else { return }
        await relocate(item, action: "move") { try FileOperations.move(item, toFolder: folder, inVault: root) }
    }

    /// What a sidebar row drags: its file, which a folder takes to move it, and a link to it as text, which the
    /// editor takes. An attachment's link embeds it, as when Obsidian drops a file in a note.
    func drag(_ item: VaultItem) -> SidebarDrag {
        guard item.kind != .folder, let root else { return SidebarDrag(url: item.url, text: item.path) }
        let formatter = LinkFormatter(resolver: resolver, settings: AppSettings(vault: root))
        return SidebarDrag(url: item.url, text: formatter.link(to: item, from: "", isEmbed: item.kind == .attachment))
    }

    /// Moves the vault files among `urls` into `folder`, the way a drop on a folder row does. Returns false when
    /// none can go there, as for files from outside the vault, or a folder dropped into itself.
    func moveDropped(_ urls: [URL], toFolder folder: String) -> Bool {
        guard let root else { return false }
        let items = urls
            .compactMap { FileOperations.vaultPath(of: $0, inVault: root).flatMap(tree.item(atPath:)) }
            .filter { destinations(for: $0).contains(folder) }
        guard !items.isEmpty else { return false }
        Task {
            for item in items {
                await move(item, toFolder: folder)
            }
        }
        return true
    }

    /// Whether Move To… has a folder to offer for `item`.
    func canMove(_ item: VaultItem) -> Bool {
        !destinations(for: item).isEmpty
    }

    /// The folders `item` can move to: every folder but the one it's in, itself and the ones inside it. `""` is
    /// the vault folder.
    func destinations(for item: VaultItem) -> [String] {
        let current = item.path.split(separator: "/").dropLast().joined(separator: "/")
        let folders = [""] + tree.folderPaths
        return folders.filter { folder in
            folder != current && !(item.kind == .folder && (folder == item.path || folder.hasPrefix(item.path + "/")))
        }
    }

    /// Runs `perform`, which moves `item` on disk and returns its new path, then has the window follow the item
    /// and updates the links the move broke, asking first unless the vault always updates them.
    /// `action` names it for an error: `rename` or `move`.
    private func relocate(_ item: VaultItem, action: String, perform: () throws -> String) async {
        // The plan compares each file with what it holds now, so the open note's and canvas's edits go to disk
        // first. A canvas's edits left unsaved would end in a conflict, where Keep Mine undoes the update.
        openNote?.saveIfNeeded()
        openCanvas?.document.saveIfNeeded()
        if let note = openNote, note.isDirty, note.item.path == item.path || note.item.path.hasPrefix(item.path + "/") {
            errorMessage = "“\(note.item.name)” has edits that couldn't be saved. Use the banner above the note to keep or drop them first."
            return
        }
        if let base = openBase, !saveBaseSource(), base.item.path == item.path || base.item.path.hasPrefix(item.path + "/") {
            errorMessage = "“\(base.item.name)” has edits that couldn't be saved. Use the banner above the source to keep or drop them first."
            return
        }
        // A cell left mid-edit is saved to the base before its file moves.
        openBase?.commitEdit()

        let entries = await index.currentEntries(for: tree.allFiles)
        let before = resolver
        let note = openNote
        let noteOldPath = note?.item.path
        let destination: String
        do {
            destination = try perform()
        } catch {
            errorMessage = "Couldn't \(action) “\(item.name)”. \(error.localizedDescription)"
            return
        }
        guard destination != item.path else { return }

        let move = FileMove(source: item.path, destination: destination)
        follow(move)
        await planLinkUpdate(for: move, from: item, before: before, entries: entries, note: note, noteOldPath: noteOldPath)
    }

    /// `note` is the note open when the move happened, which the plan leaves to the editor. Another note can open
    /// while the plan runs in the background.
    private func planLinkUpdate(
        for move: FileMove, from item: VaultItem, before: LinkResolver, entries: [String: VaultIndex.Entry],
        note: NoteSession?, noteOldPath: String?
    ) async {
        guard let root else { return }
        let settings = AppSettings(vault: root)
        let rewriter = LinkRewriter(move: move, before: before, after: resolver, settings: settings)
        let after = tree
        let notePath = note?.item.path
        let update = await Task.detached {
            LinkUpdate(rewriter: rewriter, entries: entries, after: after, skipping: notePath.map { [$0] } ?? [])
        }.value

        let noteRewrite = note.flatMap { note in noteOldPath.flatMap { rewriter.rewrite(note.text, notePath: $0) } }
        let fileCount = update.changes.count + (noteRewrite == nil ? 0 : 1)
        guard fileCount > 0 else { return }

        let request = PendingLinkUpdate(
            update: update,
            note: noteRewrite == nil ? nil : note,
            noteOldPath: noteRewrite == nil ? nil : noteOldPath,
            fileCount: fileCount,
            linkCount: update.linkCount + (noteRewrite?.linkCount ?? 0),
            summary: Self.summary(of: move, item: item)
        )
        if asksBeforeUpdatingLinks(settings) {
            pendingLinkUpdate = request
        } else {
            apply(request)
        }
    }

    /// Obsidian updates links silently only when Automatically update internal links is on. A vault that
    /// doesn't say gets asked, as Obsidian asks.
    private func asksBeforeUpdatingLinks(_ settings: AppSettings) -> Bool {
        #if DEBUG
        // `scripts/snapshot.sh` uses a vault that always updates links. This reaches the question anyway.
        if ProcessInfo.processInfo.environment["OS_ASK_LINKS"] != nil { return true }
        #endif
        return settings.alwaysUpdateLinks != true
    }

    /// Writes the planned links. A file that changed since the plan stays as it is, and the alert names it.
    func apply(_ request: PendingLinkUpdate) {
        pendingLinkUpdate = nil
        let rewriter = request.update.rewriter
        var failed: [String] = []
        if let note = request.note, let oldPath = request.noteOldPath {
            if note === openNote {
                rewriteInEditor(note, oldPath: oldPath, rewriter: rewriter)
            } else if !rewriteOnDisk(note.item, oldPath: oldPath, rewriter: rewriter) {
                failed.append(note.item.name)
            }
        }
        // A note that opened after the move was planned from its file. Writing that file under the editor would
        // leave the editor with a conflict at its next save, so it changes in the editor too.
        var inEditor: Set<String> = []
        if let note = openNote, note !== request.note,
           let change = request.update.changes.first(where: { $0.file.path == note.item.path }) {
            rewriteInEditor(note, oldPath: change.oldPath, rewriter: rewriter)
            inEditor.insert(change.file.path)
        }
        let outcome = request.update.save(skipping: inEditor)
        didWriteFile()

        let skipped = failed + (outcome.changedOnDisk + outcome.failed).map { $0.split(separator: "/").last.map(String.init) ?? $0 }
        if !skipped.isEmpty {
            let names = skipped.map { "“\($0)”" }.joined(separator: ", ")
            errorMessage = "Some links weren't updated, because these files changed while the update waited or couldn't be saved: \(names)."
        }
    }

    /// An edit in the editor, which keeps its undo steps and caret, and saves as after typing.
    private func rewriteInEditor(_ note: NoteSession, oldPath: String, rewriter: LinkRewriter) {
        if let rewrite = rewriter.rewrite(note.text, notePath: oldPath) {
            note.replace(rewrite.edits, actionName: "Update Links")
        }
    }

    /// For a note that closed while the question was up, so its edits are on disk now.
    private func rewriteOnDisk(_ file: VaultItem, oldPath: String, rewriter: LinkRewriter) -> Bool {
        do {
            let snapshot = try NoteStore.load(file.url)
            if let rewrite = rewriter.rewrite(snapshot.text, notePath: oldPath) {
                _ = try NoteStore.save(rewrite.text, to: file.url, replacing: snapshot)
            }
            return true
        } catch {
            return false
        }
    }

    private static func summary(of move: FileMove, item: VaultItem) -> String {
        let oldFolder = move.source.split(separator: "/").dropLast().joined(separator: "/")
        let newFolder = move.destination.split(separator: "/").dropLast().joined(separator: "/")
        let newName = move.destination.split(separator: "/").last.map(String.init) ?? move.destination
        if oldFolder == newFolder {
            // Named as the sidebar names them: notes, bases and canvases without their extension.
            let shown = [.note, .base, .canvas].contains(item.kind) ? (newName as NSString).deletingPathExtension : newName
            return "“\(item.name)” is now “\(shown)”."
        }
        let folder = newFolder.isEmpty ? "the vault folder" : "“" + newFolder.split(separator: "/").joined(separator: " › ") + "”"
        return "“\(item.name)” moved to \(folder)."
    }

    // MARK: Delete

    /// Deletes `item`, asking first when the vault's Confirm file deletion setting is on.
    func requestDelete(_ item: VaultItem) {
        guard let root else { return }
        let settings = AppSettings(vault: root)
        if settings.promptDelete {
            pendingDeletion = PendingDeletion(item: item, trashOption: settings.trashOption)
        } else {
            delete(item)
        }
    }

    /// Deletes `item` where the vault's Deleted files setting sends it. Links to it stay, as in Obsidian.
    /// `stopsAsking` turns off Confirm file deletion in the vault's settings.
    func delete(_ item: VaultItem, stopsAsking: Bool = false) {
        pendingDeletion = nil
        guard let root else { return }
        if stopsAsking {
            do {
                try AppSettings.update(inVault: root) { $0.promptDelete = false }
            } catch {
                errorMessage = "Couldn't change the vault's settings: \(error.localizedDescription)"
            }
        }
        guard leaveFiles(inside: item.path) else { return }
        do {
            try FileOperations.delete(item, inVault: root, option: AppSettings(vault: root).trashOption)
        } catch {
            errorMessage = "Couldn't delete “\(item.name)”: \(error.localizedDescription)"
        }
        expandedFolders = expandedFolders.filter { $0 != item.path && !$0.hasPrefix(item.path + "/") }
        reloadTree()
    }

    // MARK: New folders and renaming in place

    /// Creates `Untitled` in the folder at `parent`, by default the selected folder or the selected file's, and
    /// starts renaming it. The selection stays, so the open note stays open, as in Obsidian.
    func createFolder(in parent: String? = nil) {
        guard let root else { return }
        let parent = parent ?? selectedItem.map { item in
            item.kind == .folder ? item.path : item.path.split(separator: "/").dropLast().joined(separator: "/")
        } ?? ""
        do {
            let path = try FileOperations.createFolder(in: parent, inVault: root)
            reloadTree()
            expandFolders(above: path)
            renamingPath = path
        } catch {
            errorMessage = "Couldn't create a folder: \(error.localizedDescription)"
        }
    }

    /// Starts renaming the selected item's sidebar row, the way F2 does, opening the folders around it.
    func renameSelection() {
        guard let item = selectedItem else { return }
        reveal(item)
        renamingPath = item.path
    }
}

extension [VaultItem] {
    /// Every folder's path, parents before their children.
    var folderPaths: [String] {
        flatMap { item in
            item.kind == .folder ? [item.path] + (item.children ?? []).folderPaths : []
        }
    }
}

/// A sidebar row on the move: its file URL first, for folders and the Finder, then its link as plain text.
struct SidebarDrag: Transferable {
    let url: URL
    let text: String

    static var transferRepresentation: some TransferRepresentation {
        ProxyRepresentation(exporting: \.url)
        ProxyRepresentation(exporting: \.text)
    }
}
