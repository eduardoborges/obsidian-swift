import AppKit
import VaultKit

extension VaultModel {
    // MARK: Links

    /// Opens what a click on `link` points to. Every link the app shows comes through here, from the editor,
    /// reading view or a base. `sourcePath` is the note that holds the link, which relative links and
    /// `[[#Heading]]` start from, and nil for a link no note holds.
    ///
    /// A link to a heading or block opens the note there, and one to the note already open scrolls it. A link
    /// to a note that doesn't exist creates the note, as in Obsidian.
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
        }

        if let file {
            open(file, at: subpath)
        } else if target.isEmpty {
            // `[[#Heading]]` outside a note, as in a base, has no note to scroll.
            NSSound.beep()
        } else {
            createLinkedNote(target, from: sourcePath)
        }
    }

    /// A link in a base cell, which no note holds. A formula such as `link("Note#Plan")` can put a heading in the
    /// target, so it's read the way a wikilink's text is, and a click never creates `Note#Plan.md`.
    func follow(_ link: WikiLink) {
        let parsed = InlineScanner.matches(in: "[[\(link.target)]]").first.flatMap { match -> WikiLink? in
            guard case .wikiLink(let wikiLink) = match.kind else { return nil }
            return wikiLink
        }
        follow(.wiki(parsed ?? link), from: nil)
    }

    /// Opens `file`, scrolled to `subpath` when it's a note. A note that's already open scrolls there, or to its
    /// top without a subpath.
    func open(_ file: VaultItem, at subpath: LinkSubpath?) {
        let isOpen = file.path == selection
        pendingAnchor = file.kind == .note && (subpath != nil || isOpen) ? NoteAnchor(path: file.path, subpath: subpath) : nil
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
        isMovingThroughHistory = true
        defer { isMovingThroughHistory = false }
        open(file, at: entry.subpath)
    }
}
