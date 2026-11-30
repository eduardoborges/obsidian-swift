import AppKit
import VaultKit

extension VaultModel {
    // MARK: Links from outside

    /// A link that reached the app from another app, a browser or `open`. An `obsidian://` link goes on to
    /// Obsidian.app unless the user made this app its default. One that arrives while the app is still opening
    /// the vault waits for it.
    func openIncoming(_ url: URL) {
        guard waitingLinks == nil else {
            waitingLinks?.append(url)
            return
        }
        switch ObsidianLinks.shared.route(url) {
        case .forward:
            ObsidianLinks.shared.forward(url)
        case .handle:
            run(url.absoluteString)
        }
    }

    /// Called once `start` has opened the vault.
    func runWaitingLinks() {
        let waiting = waitingLinks ?? []
        waitingLinks = nil
        waiting.forEach(openIncoming)
    }

    // MARK: Running a link

    /// Runs an `obsidian://` or `obsidian-swift://` link in the app, as a click on one in a note does.
    func run(_ link: String) {
        do {
            run(try ObsidianURI(parsing: link))
        } catch {
            errorMessage = "Couldn't open “\(link)”. \(error.localizedDescription)"
        }
    }

    /// File › Open Today's Daily Note, which does what `obsidian://daily` does.
    func openDailyNote() {
        run(ObsidianURI(action: .daily(ObsidianURI.NoteRequest())))
    }

    /// File › New Unique Note, which does what `obsidian://unique` does.
    func createUniqueNote() {
        run(ObsidianURI(action: .unique(ObsidianURI.NoteRequest())))
    }

    private func run(_ uri: ObsidianURI) {
        do {
            let plan = try uri.plan(in: uriContext())
            perform(plan, for: uri)
        } catch {
            fail(uri, error.localizedDescription)
        }
    }

    private func uriContext() -> URIContext {
        // A link can come while the app sits in the background, after a change in Obsidian's settings.
        reloadConfig()
        let note = openNote
        let tree = tree
        return URIContext(
            vault: root, tree: tree, config: config, currentFile: selectedItem?.kind == .folder ? nil : selection,
            readNote: { path in
                if let note, note.item.path == path { return note.text }
                return (tree.item(atPath: path)?.url).flatMap { try? NoteStore.load($0).text }
            },
            clipboard: { NSPasteboard.general.string(forType: .string) }
        )
    }

    private func perform(_ plan: URIPlan, for uri: ObsidianURI) {
        switch plan {
        case .showVault:
            break
        case .open(let path, let subpath):
            guard let file = tree.item(atPath: path) else { return fail(uri, URIProblem.fileNotFound(path).localizedDescription) }
            pendingFocus = file.path
            open(file, at: subpath)
            succeed(uri, file: file)
        case .write(let write, let opens):
            guard let file = self.write(write, for: uri) else { return }
            // A note that's open already stays where it's scrolled to.
            if opens, file.path != selection {
                if write.original == nil {
                    mode = .editing
                }
                pendingFocus = file.path
                open(file, at: nil)
            }
            succeed(uri, file: file)
        case .search(let query):
            searchRequest = query
        case .chooseVault:
            isChoosingVault = true
        case .copyAddress:
            copyAddress(for: uri)
        }
    }

    /// Writes a planned note: a new file, an edit in the editor when the note is open, or a save that checks the
    /// file still holds what the plan read. Returns the note, or nil after saying what went wrong.
    private func write(_ write: NoteWrite, for uri: ObsidianURI) -> VaultItem? {
        guard let root else { return nil }
        let url = root.appending(path: write.path)
        do {
            if let original = write.original {
                if let note = openNote, note.item.path == write.path {
                    guard note.text == original else { throw NoteStoreError.changedOnDisk }
                    if let edit = TextEdit.change(from: original, to: write.text) {
                        note.replace([edit], actionName: undoName(for: uri))
                    }
                } else {
                    let snapshot = try NoteStore.load(url)
                    guard snapshot.text == original else { throw NoteStoreError.changedOnDisk }
                    _ = try NoteStore.save(write.text, to: url, replacing: snapshot)
                    didWriteFile()
                }
            } else {
                try NoteStore.createNote(at: url, text: write.text)
                reloadTree()
            }
        } catch {
            let reason = error as? NoteStoreError == .changedOnDisk
                ? "It changed while the link ran. Try the link again."
                : error.localizedDescription
            fail(uri, "Couldn't write “\(write.path)”. \(reason)")
            return nil
        }
        guard let file = tree.item(atPath: write.path) else {
            fail(uri, URIProblem.fileNotFound(write.path).localizedDescription)
            return nil
        }
        return file
    }

    /// What Edit › Undo calls a link's change to the open note.
    private func undoName(for uri: ObsidianURI) -> String {
        if case .new(let request) = uri.action, request.placement == .overwrite { return "Replace from Link" }
        return "Add from Link"
    }

    /// `hook-get-address`, answered as Obsidian answers it.
    private func copyAddress(for uri: ObsidianURI) {
        guard let root else { return }
        let file = selectedItem.flatMap { $0.kind == .folder ? nil : $0 }
        let reply = uri.addressReply(
            vault: root.lastPathComponent, openFile: file.map { ($0.name, $0.path) },
            allowsCallbacks: ObsidianLinks.shared.allowsCallbacks
        )
        switch reply {
        case .nothing:
            break
        case .success:
            if let file { succeed(uri, file: file) }
        case .copy(let link):
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(link, forType: .string)
        case .error(let url):
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: Callbacks

    /// Opens `x-success` with the file's name, its `obsidian://` link and its `file://` URL, when the user allows
    /// URI callbacks.
    private func succeed(_ uri: ObsidianURI, file: VaultItem) {
        guard ObsidianLinks.shared.allowsCallbacks, let callback = uri.successCallback, let root else { return }
        let parameters: KeyValuePairs = [
            "name": file.name,
            "url": ObsidianURI.openURL(vault: root.lastPathComponent, path: file.path),
            "file": file.url.absoluteString,
        ]
        if let url = ObsidianURI.callbackURL(callback, adding: parameters) {
            NSWorkspace.shared.open(url)
        }
    }

    /// Opens `x-error` with the message when the user allows URI callbacks, and otherwise says it in an alert.
    private func fail(_ uri: ObsidianURI, _ message: String) {
        if ObsidianLinks.shared.allowsCallbacks, let callback = uri.errorCallback,
           let url = ObsidianURI.callbackURL(callback, adding: ["errorMessage": message]) {
            NSWorkspace.shared.open(url)
            return
        }
        errorMessage = message
    }

    // MARK: Copy Obsidian URL

    /// The `obsidian://open` link to `item`, as Obsidian's Copy Obsidian URL writes it.
    func obsidianURL(for item: VaultItem) -> String? {
        guard let root, item.kind != .folder else { return nil }
        return ObsidianURI.openURL(vault: root.lastPathComponent, path: item.path)
    }

    func copyObsidianURL(for item: VaultItem) {
        guard let url = obsidianURL(for: item) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url, forType: .string)
    }
}

extension NoteStore {
    /// Creates a note holding `text` at `url`, and any folders it needs. Throws when a file is already there.
    static func createNote(at url: URL, text: String) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url, options: .withoutOverwriting)
    }
}
