import AppKit
import VaultKit

extension VaultModel {
    // MARK: Links

    /// Opens what a click on `link` points to. Every link the app shows comes through here, from the editor,
    /// reading view or a base. `sourcePath` is the note that holds the link, which relative links and
    /// `[[#Heading]]` start from, and nil for a link no note holds.
    ///
    /// A link to a heading or block opens the note there, and one to the note already open scrolls it.
    func follow(_ link: NoteLink, from sourcePath: String?) {
        let subpath: LinkSubpath?
        let file: VaultItem?
        switch link {
        case .wiki(let wikiLink):
            subpath = wikiLink.subpath
            file = sourcePath.map { resolver.resolve(wikiLink, from: $0) } ?? resolver.resolve(wikiLink)
        case .path(let destination):
            guard let markdown = MarkdownLinkDestination(destination) else {
                NSSound.beep()
                return
            }
            subpath = markdown.subpath
            file = resolver.resolve(markdownPath: destination, from: sourcePath ?? "")
        }

        guard let file else {
            NSSound.beep()
            return
        }
        open(file, at: subpath)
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
}
