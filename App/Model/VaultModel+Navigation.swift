import AppKit
import VaultKit

extension VaultModel {
    // MARK: Links

    /// Opens what a click on `link` points to. Every link in a note comes through here, from the editor or
    /// reading view. `sourcePath` is the note that holds the link, which relative links and `[[#Heading]]` start
    /// from, and nil for a link no note holds.
    ///
    /// A link to a heading or block opens the note there, and one to the note already open scrolls it. A link
    /// to a note that doesn't exist creates the note, as in Obsidian. An `obsidian://` link runs in the app, and a
    /// tag searches the vault for it.
    func follow(_ link: NoteLink, from sourcePath: String?) {
        let target: String
        let subpath: LinkSubpath?
        let file: VaultItem?
        switch link {
        case .wiki(let wikiLink):
            target = wikiLink.target
            subpath = wikiLink.subpath
            file = sourcePath.map { resolver.resolve(wikiLink, from: $0) } ?? resolver.resolve(wikiLink)
        case .path(let destination):
            guard let markdown = MarkdownLinkDestination(destination) else {
                NSSound.beep()
                return
            }
            target = markdown.path
            subpath = markdown.subpath
            file = resolver.resolve(markdownPath: destination, from: sourcePath ?? "")
        case .uri(let url):
            // Runs here, never through Launch Services, which could hand it to Obsidian.app.
            run(url.absoluteString)
            return
        case .tag(let name):
            search(tag: name)
            return
        }

        if let file {
            open(file, at: subpath)
        } else if target.isEmpty {
            // `[[#Heading]]` outside a note has no note to scroll.
            NSSound.beep()
        } else {
            createLinkedNote(target, from: sourcePath)
        }
    }

    /// A link in a base cell, which no note holds. One that matches no file beeps: a cell's link can be a file's
    /// path without its extension, and creating a note for it would leave a stray file in the vault. A base keeps
    /// the heading of `link("Note#Plan")` apart from its target, and that heading comes first.
    func follow(_ link: WikiLink) {
        guard let (file, subpath) = resolver.resolve(baseCellLink: link.target) else {
            NSSound.beep()
            return
        }
        open(file, at: link.subpath ?? subpath)
    }

    /// Opens `file`, scrolled to `subpath` when it's a note, or at the page a PDF link names (`#page=3`). A file
    /// that's already open scrolls there, or to its top without a subpath.
    func open(_ file: VaultItem, at subpath: LinkSubpath?) {
        let isOpen = file.path == selection
        let takesAnchor = file.kind == .note || EmbedKind(file: file) == .pdf
        pendingAnchor = takesAnchor && (subpath != nil || isOpen) ? NoteAnchor(path: file.path, subpath: subpath) : nil
        if isOpen {
            // The selection stays, so `openSelection` won't record this.
            recordVisit(to: file)
        } else {
            reveal(file)
        }
    }

    /// Creates the note an unresolved link names and opens it for editing. Beeps for a link to another kind of
    /// file, and explains a name Obsidian can't store.
    private func createLinkedNote(_ target: String, from sourcePath: String?) {
        guard let root else { return }
        do {
            let path = try MissingNote.path(
                forLinkTarget: target, from: sourcePath, location: NewNoteLocation(vault: root), in: tree
            )
            createNote(atPath: path, named: target)
        } catch {
            switch error {
            case .notANote:
                NSSound.beep()
            case .invalidName(let problem):
                errorMessage = "Couldn't create a note for “\(target)”. \(problem.localizedDescription)"
            }
        }
    }

    // MARK: History

    var canGoBack: Bool {
        history.back.contains(where: isAvailable)
    }

    var canGoForward: Bool {
        history.forward.contains(where: isAvailable)
    }

    func goBack() {
        let isAvailable = isAvailable
        show(history.goBack(where: isAvailable))
    }

    func goForward() {
        let isAvailable = isAvailable
        show(history.goForward(where: isAvailable))
    }

    /// Adds the file the window shows now to the history, unless Back or Forward opened it.
    func recordVisit(to file: VaultItem) {
        guard !isMovingThroughHistory else { return }
        let subpath = pendingAnchor?.path == file.path ? pendingAnchor?.subpath : nil
        history.visit(NavigationHistory.Entry(path: file.path, subpath: subpath))
    }

    /// Files deleted or moved since they were opened drop out of the history.
    private var isAvailable: (NavigationHistory.Entry) -> Bool {
        let tree = tree
        return { tree.item(atPath: $0.path) != nil }
    }

    private func show(_ entry: NavigationHistory.Entry?) {
        guard let entry, let file = tree.item(atPath: entry.path) else {
            NSSound.beep()
            return
        }
        // The view that had the keyboard leaves the window with the file it showed, so the next file's view
        // takes it, as after the quick switcher.
        if keyboardLeavesWithTheFile {
            pendingFocus = file.path
        }
        isMovingThroughHistory = true
        defer { isMovingThroughHistory = false }
        open(file, at: entry.subpath)
    }

    /// Whether the keyboard is in the file's view or nowhere. The sidebar, the inspector and a search field in
    /// the toolbar keep it, as Finder's sidebar does on Back.
    private var keyboardLeavesWithTheFile: Bool {
        guard let window = NSApp.keyWindow ?? NSApp.mainWindow else { return false }
        var responder = window.firstResponder
        let fieldEditor = responder as? NSTextView
        if let fieldEditor, fieldEditor.isFieldEditor {
            responder = fieldEditor.delegate as? NSResponder
        }
        guard let view = responder as? NSView else { return true }
        var ancestor = view.superview
        while let current = ancestor {
            // AppKit can wrap an item's view, so the item is the one whose view holds the responder.
            if let split = current as? NSSplitView, let controller = split.delegate as? NSSplitViewController,
               let item = controller.splitViewItems.first(where: { view.isDescendant(of: $0.viewController.view) }) {
                return item.behavior != .sidebar && item.behavior != .inspector
            }
            ancestor = current.superview
        }
        // Outside the split view, as in the toolbar.
        return fieldEditor?.isFieldEditor != true
    }
}
