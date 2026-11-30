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

    /// A link in a base cell, which no note holds.
    func follow(_ link: WikiLink) {
        follow(.wiki(link), from: nil)
    }

    /// Opens `file`, scrolled to `subpath` when it's a note. A note that's already open scrolls there, or to its
    /// top without a subpath.
    func open(_ file: VaultItem, at subpath: LinkSubpath?) {
        let isOpen = file.path == selection
        pendingAnchor = file.kind == .note && (subpath != nil || isOpen) ? NoteAnchor(path: file.path, subpath: subpath) : nil
        if !isOpen {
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
}
