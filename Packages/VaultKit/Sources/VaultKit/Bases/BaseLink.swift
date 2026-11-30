import Foundation

/// A link inside a base: one a property holds, like `"[[Duna#Enredo|o livro]]"`, or one a formula makes with
/// `link()` or `asLink()`. It keeps its heading and display text, so a cell can show what the note shows.
public struct BaseLink: Equatable, Sendable {
    /// What the link shows in place of its target.
    public enum Display: Equatable, Sendable {
        case text(String)
        /// An icon from `icon()`, as in `link("Nova nota", icon("plus"))`.
        case icon(String)
    }

    /// As written, without brackets, heading or alias: `Leituras/Duna`. Empty for a link to a heading in the
    /// same note.
    public var target: String
    /// The heading or `^block` after `#`.
    public var subpath: String?
    public var display: Display?
    /// The note the link is written in, which it resolves from: set for the links `file.links` reads from a
    /// note. `nil` for links in properties and links formulas make, which resolve from the row's note.
    var source: String?
    /// The link as the note's metadata holds it, for the links `file.links` reads, so it resolves as the
    /// index resolves it. A Markdown link whose folder moved then still finds its file by name.
    var indexed: IndexedLink?

    public init(target: String, subpath: String? = nil, display: Display? = nil) {
        self.target = target
        self.subpath = subpath
        self.display = display
    }

    /// A link `NoteMetadata` found in the note at `source`. A Markdown link's path is percent-decoded, so
    /// `Roteiro%20do%20app.md` becomes `Roteiro do app.md`.
    init(_ link: IndexedLink, in source: String) {
        if link.source == .markdownLink, let destination = MarkdownLinkDestination(link.target + (link.subpath.map { "#" + $0 } ?? "")) {
            self.init(target: destination.path, subpath: destination.heading)
        } else {
            self.init(target: link.target, subpath: link.subpath)
        }
        self.source = source
        indexed = link
    }

    init(_ link: WikiLink) {
        self.init(
            target: link.target,
            subpath: link.heading.flatMap { $0.isEmpty ? nil : $0 },
            display: link.alias.flatMap { $0.isEmpty ? nil : .text($0) }
        )
    }

    /// The link as a note writes it, to follow or resolve.
    public var wikiLink: WikiLink {
        WikiLink(target: target, heading: subpath, alias: displayText)
    }

    /// `[[target#subpath|alias]]`, the way a property writes it. An icon can't be written, so it's left out.
    public var wikiText: String {
        let subpath = subpath.map { "#" + $0 } ?? ""
        let alias = displayText.map { "|" + $0 } ?? ""
        return "[[\(target)\(subpath)\(alias)]]"
    }

    /// The target and heading as written, for comparing links that point to no file.
    var writtenTarget: String {
        (target + (subpath.map { "#" + $0 } ?? "")).precomposedStringWithCanonicalMapping
    }

    /// What a cell shows: the display text, or the target and its heading as reading view shows them.
    public var label: String {
        wikiLink.displayText
    }

    private var displayText: String? {
        switch display {
        case .text(let text): text
        case .icon, nil: nil
        }
    }
}

extension BaseLink: ExpressibleByStringLiteral {
    /// A link to `"Duna"`, with no heading or display text.
    public init(stringLiteral target: String) {
        self.init(target: target)
    }
}
