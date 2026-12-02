import Foundation

/// Keeps the links to a view of a base, like `![[Guias.base#Pendentes]]`, pointing at it once the view is renamed, as
/// Obsidian does when the name field of Configure view loses the keyboard.
///
/// A link counts when it reaches the base and its subpath names the old view the way Obsidian compares them: case
/// doesn't count and punctuation reads as a space. The subpath becomes the new name, with the characters a link can't
/// hold turned into spaces, and the rest of the link stays as written, alias and `!` included. Wikilinks, embeds and
/// Markdown links in the body change, and so do the wikilinks in properties. Links in code stay as written.
public struct ViewLinkRewriter: Sendable {
    public let base: VaultItem
    /// What the links' subpath becomes.
    public let subpath: String
    private let oldKey: String
    private let resolver: LinkResolver

    public init(base: VaultItem, renaming oldName: String, to newName: String, resolver: LinkResolver) {
        self.base = base
        subpath = Self.subpath(forView: newName)
        oldKey = AnchorLocator.key(oldName)
        self.resolver = resolver
    }

    /// Whether a link's `subpath` names the view called `view`, as Obsidian compares them.
    public static func names(_ subpath: String, view: String) -> Bool {
        AnchorLocator.key(subpath) == AnchorLocator.key(view)
    }

    /// Whether `link`, written in the note at `notePath`, names the view. The index's links pick the notes to read.
    public func names(_ link: IndexedLink, from notePath: String) -> Bool {
        guard let written = link.subpath else { return false }
        let name = link.source == .markdownLink ? written.removingPercentEncoding ?? written : written
        return AnchorLocator.key(name) == oldKey && resolver.resolve(link, from: notePath)?.path == base.path
    }

    /// `text` is the note at `notePath`. Nil when no link in it names the view, or the new name leaves nothing to write.
    public func rewrite(_ text: String, notePath: String) -> LinkRewriter.Rewrite? {
        guard !subpath.isEmpty else { return nil }
        var scan = BodyScan(note: ParsedNote(text))
        scan.run()
        var edits: [LinkRewriter.Edit] = []
        for (range, link) in scan.links where names(link, from: notePath) {
            let edit = switch link.source {
            case .markdownLink: markdownEdit(range, path: link.target, in: text)
            case .wikiLink, .property: wikiLinkEdit(range, in: text, inFrontmatter: false)
            }
            edits += edit.map { [$0] } ?? []
        }
        for (range, link) in scan.frontmatterLinks
        where names(IndexedLink(source: .wikiLink, target: link.target, subpath: link.heading), from: notePath) {
            edits += wikiLinkEdit(range, in: text, inFrontmatter: true).map { [$0] } ?? []
        }
        let kept = LinkRewriter.withoutOverlaps(edits)
        guard !kept.isEmpty else { return nil }
        return LinkRewriter.Rewrite(
            text: LinkRewriter.applying(kept, to: text),
            linkCount: kept.count,
            edits: kept.map { TextEdit(range: NSRange($0.range, in: text), replacement: $0.text, caret: nil) }
        )
    }

    /// The subpath a link writes for a view named `name`, as Obsidian writes it: `:`, `#`, `|`, `^`, `\`, line breaks,
    /// `%%`, `[[` and `]]` become spaces, and runs of spaces one.
    static func subpath(forView name: String) -> String {
        name.replacing(/[:#|^\\\r\n]|%%|\[\[|\]\]/, with: " ")
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }

    /// `range` holds `[[…]]` or `![[…]]`. What follows the first `#`, up to the alias, becomes the new subpath.
    private func wikiLinkEdit(_ range: Range<String.Index>, in text: String, inFrontmatter: Bool) -> LinkRewriter.Edit? {
        let written = text[range]
        guard let open = written.range(of: "[[")?.upperBound, written.hasSuffix("]]") else { return nil }
        let inner = written[open..<written.index(written.endIndex, offsetBy: -2)]
        guard let hash = inner.firstIndex(of: "#") else { return nil }
        let start = inner.index(after: hash)
        // The subpath runs to the alias's `|`, or to the `\|` a table writes.
        var end = inner[start...].firstIndex(of: "|") ?? inner.endIndex
        if end < inner.endIndex, end > start, inner[inner.index(before: end)] == "\\" {
            end = inner.index(before: end)
        }
        let quote = inFrontmatter ? LinkRewriter.yamlQuote(at: range.lowerBound, in: text) : nil
        let replacement = LinkRewriter.escaped(subpath, inYAMLQuote: quote)
        guard inner[start..<end] != replacement else { return nil }
        return LinkRewriter.Edit(range: start..<end, text: replacement)
    }

    /// `range` holds the whole `[label](destination)` or `![alt](destination)`, whose destination is `path#subpath`.
    /// The new subpath is percent-encoded like a link Obsidian writes, or keeps its spaces between `<` and `>`.
    private func markdownEdit(_ range: Range<String.Index>, path: String, in text: String) -> LinkRewriter.Edit? {
        guard let pathRange = LinkRewriter.writtenPath(path, inLinkAt: range, of: text),
              pathRange.upperBound < range.upperBound, text[pathRange.upperBound] == "#" else { return nil }
        let isAngled = pathRange.lowerBound > text.startIndex && text[text.index(before: pathRange.lowerBound)] == "<"
        let start = text.index(after: pathRange.upperBound)
        let end = text[start..<range.upperBound].firstIndex { isAngled ? $0 == ">" : $0 == ")" || $0.isWhitespace } ?? range.upperBound
        let replacement = isAngled
            ? subpath.replacingOccurrences(of: "<", with: "%3C").replacingOccurrences(of: ">", with: "%3E")
            : LinkFormatter.encoded(subpath)
        guard text[start..<end] != replacement else { return nil }
        return LinkRewriter.Edit(range: start..<end, text: replacement)
    }
}

extension BaseFile {
    /// The view `other` renames, when that's the only name that changed and the views kept their order, as after
    /// Rename View.
    public func renamedView(in other: BaseFile) -> (old: String, new: String)? {
        let before = views.map(\.name)
        let after = other.views.map(\.name)
        guard before.count == after.count else { return nil }
        let changed = before.indices.filter { before[$0] != after[$0] }
        guard changed.count == 1, let index = changed.first else { return nil }
        return (before[index], after[index])
    }
}
