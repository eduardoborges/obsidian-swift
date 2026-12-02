import CoreTransferable
import Foundation
import VaultKit

/// A deletion waiting for the user to confirm it, with where the vault's setting sends the items.
struct PendingDeletion {
    /// One item, or the rows picked together in the sidebar, which take one question.
    let items: [VaultItem]
    let trashOption: AppSettings.TrashOption
}

/// The files and folders Move To… picks a folder for: one item, or the rows picked together in the sidebar.
struct MoveRequest: Identifiable {
    let items: [VaultItem]

    var id: [String] {
        items.map(\.path)
    }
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
        await relocate([item], action: "rename") { try FileOperations.rename($0, to: name, inVault: root) }
    }

    /// Why `item` can't be renamed to `name`, if it can't. Rename checks it as you type.
    func renameProblem(_ item: VaultItem, to name: String) -> String? {
        let path: String
        do {
            path = try FileOperations.path(of: item, renamedTo: name)
        } catch {
            return error.localizedDescription
        }
        guard let root, path.lowercased() != item.path.lowercased(),
              FileManager.default.fileExists(atPath: root.appending(path: path).path(percentEncoded: false)) else { return nil }
        return FileOperationError.nameTaken(path.split(separator: "/").last.map(String.init) ?? path).localizedDescription
    }

    /// Moves `item` into the folder at `folder`, `""` for the vault folder, and updates the links to it.
    func move(_ item: VaultItem, toFolder folder: String) async {
        await move([item], toFolder: folder)
    }

    /// Moves `items` into the folder at `folder`, except the ones already there and the ones inside a folder among
    /// them, which go with that folder. As in Obsidian, the links they break are updated together, with one question.
    @discardableResult
    func move(_ items: [VaultItem], toFolder folder: String) async -> Bool {
        guard let root else { return false }
        return await relocate(FileOperations.outermost(items), action: "move") { try FileOperations.move($0, toFolder: folder, inVault: root) }
    }

    /// What a sidebar row drags: its file, which a folder takes to move it, and a link to it as text, which the
    /// editor takes. An attachment's link embeds it, as when Obsidian drops a file in a note.
    func drag(_ item: VaultItem) -> SidebarDrag {
        guard item.kind != .folder, let root else { return SidebarDrag(url: item.url, text: item.path) }
        let formatter = LinkFormatter(resolver: resolver, settings: AppSettings(vault: root))
        return SidebarDrag(url: item.url, text: formatter.link(to: item, from: "", isEmbed: item.kind == .attachment))
    }

    /// Moves the vault files among `urls` into `folder`, as a drop on a folder row does, with one link update for all
    /// of them. Returns false when none would move, such as files from outside the vault or already in the folder.
    /// As in Obsidian, dropping a folder on itself or on a folder inside it refuses the whole drop.
    func moveDropped(_ urls: [URL], toFolder folder: String) -> Bool {
        guard let root else { return false }
        let dropped = urls.compactMap { FileOperations.vaultPath(of: $0, inVault: root).flatMap(tree.item(atPath:)) }
        guard dropped.allSatisfy({ FileOperations.canMove($0, into: folder) }) else { return false }
        let items = FileOperations.outermost(dropped).filter { destinations(for: [$0]).contains(folder) }
        guard !items.isEmpty else { return false }
        Task { await move(items, toFolder: folder) }
        return true
    }

    /// Whether Move To… has a folder to offer for `items`.
    func canMove(_ items: [VaultItem]) -> Bool {
        !destinations(for: items).isEmpty
    }

    func canMove(_ item: VaultItem) -> Bool {
        canMove([item])
    }

    /// The folders `items` can all move to: every folder but the one they're all in, the folders among them and the
    /// ones inside those. `""` is the vault folder.
    func destinations(for items: [VaultItem]) -> [String] {
        FileOperations.destinations(for: FileOperations.outermost(items), among: [""] + tree.folderPaths)
    }

    /// Runs `perform` on each of `items`, which moves the item on disk and returns its new path, then has the
    /// window follow the items and updates the links the moves broke, asking first unless the vault always
    /// updates them. `action` names it for an error: `rename` or `move`. Returns whether any of them moved.
    @discardableResult
    private func relocate(_ items: [VaultItem], action: String, perform: (VaultItem) throws -> String) async -> Bool {
        // The plan compares each file with what it holds now, so the open note's and canvas's edits go to disk
        // first. A canvas's edits left unsaved would end in a conflict, where Keep Mine undoes the update.
        openNote?.saveIfNeeded()
        openCanvas?.document.saveIfNeeded()
        func moves(_ path: String) -> Bool {
            items.contains { path == $0.path || path.hasPrefix($0.path + "/") }
        }
        if let note = openNote, note.isDirty, moves(note.item.path) {
            errorMessage = "“\(note.item.name)” has edits that couldn't be saved. Use the banner above the note to keep or drop them first."
            return false
        }
        if let base = openBase, !saveBaseSource(), moves(base.item.path) {
            errorMessage = "“\(base.item.name)” has edits that couldn't be saved. Use the banner above the source to keep or drop them first."
            return false
        }
        // A cell left mid-edit is saved to the base before its file moves.
        openBase?.commitEdit()

        let entries = await index.currentEntries(for: tree.allFiles)
        let before = resolver
        let note = openNote
        let noteOldPath = note?.item.path
        var done: [(item: VaultItem, move: FileMove)] = []
        var failures: [(item: VaultItem, error: Error)] = []
        for item in items {
            do {
                let destination = try perform(item)
                guard destination != item.path else { continue }
                done.append((item, FileMove(source: item.path, destination: destination)))
            } catch {
                failures.append((item, error))
            }
        }
        follow(done.map(\.move))
        if let failure = failures.first {
            let names = failures.map { "“\($0.item.name)”" }.formatted(.list(type: .and))
            errorMessage = "Couldn't \(action) \(names). \(failure.error.localizedDescription)"
        }
        guard !done.isEmpty else { return false }
        await planLinkUpdate(
            for: done.map(\.move), summary: Self.summary(of: done), before: before, entries: entries, note: note, noteOldPath: noteOldPath
        )
        return true
    }

    /// `note` is the note open when the move happened, which the plan leaves to the editor. Another note can open
    /// while the plan runs in the background.
    private func planLinkUpdate(
        for moves: [FileMove], summary: String, before: LinkResolver, entries: [String: VaultIndex.Entry],
        note: NoteSession?, noteOldPath: String?
    ) async {
        guard let root else { return }
        let settings = AppSettings(vault: root)
        let rewriter = LinkRewriter(moves: moves, before: before, after: resolver, settings: settings)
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
            summary: summary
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

    /// What moved, for the alert: “Treino” is now “Força”, or 3 items moved to “Projetos”.
    private static func summary(of done: [(item: VaultItem, move: FileMove)]) -> String {
        let (item, move) = done[0]
        let oldFolder = move.source.split(separator: "/").dropLast().joined(separator: "/")
        let newFolder = move.destination.split(separator: "/").dropLast().joined(separator: "/")
        let newName = move.destination.split(separator: "/").last.map(String.init) ?? move.destination
        if oldFolder == newFolder {
            // Named as the sidebar names them: notes, bases and canvases without their extension.
            let shown = [.note, .base, .canvas].contains(item.kind) ? (newName as NSString).deletingPathExtension : newName
            return "“\(item.name)” is now “\(shown)”."
        }
        let folder = newFolder.isEmpty ? "the vault folder" : "“" + newFolder.split(separator: "/").joined(separator: " › ") + "”"
        return done.count == 1 ? "“\(item.name)” moved to \(folder)." : "\(done.count) items moved to \(folder)."
    }

    // MARK: Delete

    /// Deletes `items`, asking first when the vault's Confirm file deletion setting is on. Several rows picked
    /// together take one question.
    func requestDelete(_ items: [VaultItem]) {
        guard let root, !items.isEmpty else { return }
        let settings = AppSettings(vault: root)
        if settings.promptDelete {
            pendingDeletion = PendingDeletion(items: items, trashOption: settings.trashOption)
        } else {
            delete(items)
        }
    }

    func requestDelete(_ item: VaultItem) {
        requestDelete([item])
    }

    /// Deletes `items` where the vault's Deleted files setting sends them, each folder with everything in it. Links
    /// to them stay, as in Obsidian. `stopsAsking` turns off Confirm file deletion in the vault's settings.
    func delete(_ items: [VaultItem], stopsAsking: Bool = false) {
        pendingDeletion = nil
        guard let root else { return }
        if stopsAsking {
            do {
                try AppSettings.update(inVault: root) { $0.promptDelete = false }
            } catch {
                errorMessage = "Couldn't change the vault's settings: \(error.localizedDescription)"
            }
        }
        let option = AppSettings(vault: root).trashOption
        var failures: [(item: VaultItem, error: Error)] = []
        for item in FileOperations.outermost(items) {
            // An item whose open file can't be saved stays, and `leaveFiles` says why.
            guard leaveFiles(inside: item.path) else { continue }
            do {
                try FileOperations.delete(item, inVault: root, option: option)
                expandedFolders = expandedFolders.filter { $0 != item.path && !$0.hasPrefix(item.path + "/") }
            } catch {
                failures.append((item, error))
            }
        }
        if let failure = failures.first {
            let names = failures.map { "“\($0.item.name)”" }.formatted(.list(type: .and))
            errorMessage = "Couldn't delete \(names): \(failure.error.localizedDescription)"
        }
        reloadTree()
    }

    // MARK: New folders and renaming in place

    /// Creates `Untitled` in the folder at `parent`, by default `selectedFolder`, and starts renaming it. The
    /// selection stays, so the open note stays open, as in Obsidian.
    func createFolder(in parent: String? = nil) {
        guard let root else { return }
        let parent = parent ?? selectedFolder
        do {
            let path = try FileOperations.createFolder(in: parent, inVault: root)
            reloadTree()
            expandFolders(above: path)
            renamingPath = path
        } catch {
            errorMessage = "Couldn't create a folder: \(error.localizedDescription)"
        }
    }

    /// New Folder with Selection: creates `Untitled` in the folder that holds all of `items`, moves them into it and
    /// starts renaming it, as Obsidian does for the rows picked in its file explorer.
    func createFolder(holding items: [VaultItem]) async {
        guard let root else { return }
        let path: String
        do {
            path = try FileOperations.createFolder(in: FileOperations.commonFolder(of: items), inVault: root)
        } catch {
            errorMessage = "Couldn't create a folder: \(error.localizedDescription)"
            return
        }
        reloadTree()
        guard await move(items, toFolder: path) else {
            // Nothing went in, as when the open note has edits that couldn't be saved, so the empty folder goes too.
            let folder = root.appending(path: path)
            if (try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false)))?.isEmpty == true {
                try? FileManager.default.removeItem(at: folder)
                reloadTree()
            }
            return
        }
        explorerSelection = []
        expandFolders(above: path)
        renamingPath = path
    }

    /// File › Rename (F2). Like Obsidian's Rename file command, it gives the open note's inline title the keyboard
    /// with the name selected. When the title is off or the note is scrolled down even a little, the popover under the
    /// window's title opens, where Obsidian edits the view's header. `inSidebar`, set while the file list has the keyboard, renames
    /// the row in place instead, as F2 does in Obsidian's file explorer. Folders and files other than notes always
    /// use the row.
    func renameSelection(inSidebar: Bool) {
        // A rename already under way keeps its field.
        guard let item = selectedItem, renamingPath != item.path, !isRenamingTitle else { return }
        guard !inSidebar, item.kind == .note, openNote?.item.path == item.path else {
            reveal(item)
            renamingPath = item.path
            return
        }
        if config.app.showInlineTitle {
            pendingTitleRename = item.path
        } else {
            isRenamingTitle = true
        }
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
