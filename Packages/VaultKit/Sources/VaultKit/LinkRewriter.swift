import Foundation

/// A file or folder that went from one vault path to another, as in a rename or a move.
public struct FileMove: Equatable, Sendable {
    public let source: String
    public let destination: String

    public init(source: String, destination: String) {
        self.source = source
        self.destination = destination
    }

    /// Where `path` is after the move: the destination for the source itself, and the same place under the
    /// destination for anything inside a folder that moved. Nil for a path the move leaves alone.
    public func movedPath(_ path: String) -> String? {
        if path == source {
            return destination
        }
        guard path.hasPrefix(source + "/") else { return nil }
        return destination + path.dropFirst(source.count)
    }
}

/// Keeps a note's links pointing at the files they pointed at before a file or folder moved.
///
/// A link counts as broken by the move when the file it reached from the note's old place, looked for at its
/// new place, isn't what the same link reaches from the note's new place. Only two kinds of link can break: a
/// link to the file that moved or to a file inside the folder that moved, and a link written from the note's
/// own folder, with `./` or `../`, in a note that moved. A link to a file that stayed keeps its text even when
/// the move changes which file with that name comes first, as when a renamed folder makes another file's path
/// the shorter one. Obsidian documents its rename as updating the links to the file it moves. Wikilinks,
/// embeds, Markdown links and image links in the body change, and so do the wikilinks in the frontmatter,
/// where property links sit. Links in code stay as written, as do links that resolved to nothing.
///
/// Only a link's target changes. Its alias, heading or block, the `!` of an embed, a table's escaped pipe and
/// the rest of the text stay as written. The new target follows the vault's link format, except that a bare
/// name stays bare while no other file has it. A wikilink can't hold `#`, `|`, `[` or `]`, so a link to a name
/// with one becomes a Markdown link, which the frontmatter can't hold: a property link to such a name stays.
public struct LinkRewriter: Sendable {
    /// A note's text with its links changed.
    public struct Rewrite: Equatable, Sendable {
        public let text: String
        /// How many links changed.
        public let linkCount: Int
        /// The changes that turn the old text into `text`, in order, so an editor can make them in place.
        public let edits: [TextEdit]
    }

    /// One move for a rename, or one per item when several move together, as when a drag moves the file explorer's
    /// selection. No item is inside another, so each path moves with one of them at most.
    public let moves: [FileMove]
    /// For the vault as it was before the move, to tell what each link pointed to.
    let before: LinkResolver
    /// For the vault after the move, to tell whether a link still works and to write new targets.
    let after: LinkResolver
    private let formatter: LinkFormatter

    public init(move: FileMove, before: LinkResolver, after: LinkResolver, settings: AppSettings = AppSettings()) {
        self.init(moves: [move], before: before, after: after, settings: settings)
    }

    public init(moves: [FileMove], before: LinkResolver, after: LinkResolver, settings: AppSettings = AppSettings()) {
        self.moves = moves
        self.before = before
        self.after = after
        formatter = LinkFormatter(resolver: after, settings: settings)
    }

    /// Where `path` is after the moves. Nil for a path they leave alone.
    public func movedPath(_ path: String) -> String? {
        moves.lazy.compactMap { $0.movedPath(path) }.first
    }

    /// Where `path`, a path after the moves, was before them.
    func pathBeforeMoves(_ path: String) -> String {
        moves.lazy.compactMap { $0.reversed.movedPath(path) }.first ?? path
    }

    /// `text` is a note that was at `notePath` before the move. Nil when every link still points where it did.
    public func rewrite(_ text: String, notePath: String) -> Rewrite? {
        let newNotePath = movedPath(notePath) ?? notePath
        var scan = BodyScan(note: ParsedNote(text))
        scan.run()

        var edits: [Edit] = []
        for (range, link) in scan.links {
            let edit = switch link.source {
            case .markdownLink: markdownEdit(range, link: link, in: text, from: notePath, to: newNotePath)
            case .wikiLink, .property: wikiLinkEdit(range, in: text, from: notePath, to: newNotePath, inFrontmatter: false)
            }
            edits += edit.map { [$0] } ?? []
        }
        for (range, _) in scan.frontmatterLinks {
            edits += wikiLinkEdit(range, in: text, from: notePath, to: newNotePath, inFrontmatter: true).map { [$0] } ?? []
        }
        let kept = Self.withoutOverlaps(edits)
        guard !kept.isEmpty else { return nil }
        return Rewrite(
            text: Self.applying(kept, to: text),
            linkCount: kept.count,
            edits: kept.map { TextEdit(range: NSRange($0.range, in: text), replacement: $0.text, caret: nil) }
        )
    }

    struct Edit {
        let range: Range<String.Index>
        let text: String
    }

    /// The edits in order, without the ones that overlap an edit before them.
    static func withoutOverlaps(_ edits: [Edit]) -> [Edit] {
        var kept: [Edit] = []
        for edit in edits.sorted(by: { $0.range.lowerBound < $1.range.lowerBound }) {
            if let last = kept.last, edit.range.lowerBound < last.range.upperBound { continue }
            kept.append(edit)
        }
        return kept
    }

    /// Splices in `edits`, which are in order and don't overlap.
    static func applying(_ edits: [Edit], to text: String) -> String {
        var result = ""
        var cursor = text.startIndex
        for edit in edits {
            result += text[cursor..<edit.range.lowerBound]
            result += edit.text
            cursor = edit.range.upperBound
        }
        return result + text[cursor...]
    }

    // MARK: Deciding

    /// Whether the move breaks `link`, written in the note that was at `notePath`. It decides as `rewrite` does,
    /// so the links the index keeps can pick the notes to read.
    func breaks(_ link: IndexedLink, inNoteAt notePath: String) -> Bool {
        brokenTarget(of: link, from: notePath, to: movedPath(notePath) ?? notePath) != nil
    }

    /// The file `link` reached from `notePath` before the move, at its place after it, when the link as written
    /// reaches something else from `newNotePath`. Nil when the link still works, reached nothing, or is one the
    /// move can't break (see the type's notes). A Markdown link has to match the file's path, without the
    /// fallback to its name.
    private func brokenTarget(of link: IndexedLink, from notePath: String, to newNotePath: String) -> VaultItem? {
        guard !link.target.isEmpty else { return nil }
        let old: VaultItem?
        let current: VaultItem?
        switch link.source {
        case .markdownLink:
            let destination = link.target + (link.subpath.map { "#" + $0 } ?? "")
            old = before.resolve(markdownPath: destination, from: notePath)
            current = after.resolve(markdownPath: destination, from: newNotePath, fallingBackToName: false)
        case .wikiLink, .property:
            let wikiLink = WikiLink(target: link.target)
            old = before.resolve(wikiLink, from: notePath)
            current = after.resolve(wikiLink, from: newNotePath)
        }
        guard let old else { return nil }
        let movedTarget = movedPath(old.path)
        let isRelative = link.target.hasPrefix("./") || link.target.hasPrefix("../")
        guard movedTarget != nil || (isRelative && newNotePath != notePath) else { return nil }
        let expected = movedTarget ?? old.path
        guard current?.path != expected else { return nil }
        return after.file(atPath: expected)
    }

    /// The target to write for `file` in place of `written`, without a heading.
    private func target(for file: VaultItem, replacing written: String, from notePath: String) -> String {
        let unique = after.linkTarget(for: file)
        var target = !written.contains("/") && !unique.contains("/") ? unique : formatter.target(for: file, from: notePath)
        // `[[Treino.md]]` keeps its extension.
        if file.kind == .note, written.lowercased().hasSuffix(".md") {
            target += ".md"
        }
        return target
    }

    // MARK: Wikilinks

    /// `range` holds `[[…]]` or `![[…]]`.
    private func wikiLinkEdit(_ range: Range<String.Index>, in text: String, from notePath: String, to newNotePath: String, inFrontmatter: Bool) -> Edit? {
        let written = text[range]
        guard let open = written.range(of: "[[")?.upperBound, written.hasSuffix("]]") else { return nil }
        let inner = written[open..<written.index(written.endIndex, offsetBy: -2)]
        // The target runs to the heading's `#` or the alias's `|`, or to the `\|` a table writes.
        var end = inner.firstIndex { $0 == "#" || $0 == "|" } ?? inner.endIndex
        if end < inner.endIndex, inner[end] == "|", end > inner.startIndex, inner[inner.index(before: end)] == "\\" {
            end = inner.index(before: end)
        }
        let writtenTarget = inner[..<end].trimmingCharacters(in: .whitespaces)
        guard !writtenTarget.isEmpty else { return nil }

        let link = IndexedLink(source: .wikiLink, target: writtenTarget)
        guard let file = brokenTarget(of: link, from: notePath, to: newNotePath) else { return nil }
        let newTarget = target(for: file, replacing: writtenTarget, from: newNotePath)
        guard newTarget.contains(where: Self.wikilinkReserved.contains) else {
            let quote = inFrontmatter ? Self.yamlQuote(at: range.lowerBound, in: text) : nil
            return Edit(range: inner.startIndex..<end, text: Self.escaped(newTarget, inYAMLQuote: quote))
        }

        guard !inFrontmatter else { return nil }
        let parsed = WikiLink(inner: inner, isEmbed: written.hasPrefix("!"))
        let markdown = LinkFormatter(resolver: after, format: formatter.format, usesMarkdownLinks: true)
        return Edit(range: range, text: markdown.link(
            to: file, from: newNotePath, subpath: parsed.heading, alias: parsed.alias, isEmbed: parsed.isEmbed,
            inTable: inner.contains("\\|")
        ))
    }

    private static let wikilinkReserved: Set<Character> = ["#", "|", "[", "]"]

    /// The quote of the YAML string that `index` sits in on its line, if any: `"` or `'`.
    private static func yamlQuote(at index: String.Index, in text: String) -> Character? {
        let lineStart = text[..<index].lastIndex(of: "\n").map(text.index(after:)) ?? text.startIndex
        var quote: Character?
        var previous: Character?
        for character in text[lineStart..<index] {
            switch (quote, character) {
            case (nil, "\""), (nil, "'"): quote = character
            case ("\"", "\"") where previous != "\\": quote = nil
            case ("'", "'"): quote = nil
            default: break
            }
            previous = character
        }
        return quote
    }

    /// A target written inside a YAML string, where its quote, and a backslash in a double-quoted one, need
    /// escaping.
    private static func escaped(_ target: String, inYAMLQuote quote: Character?) -> String {
        switch quote {
        case "\"": target.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        case "'": target.replacingOccurrences(of: "'", with: "''")
        default: target
        }
    }

    // MARK: Markdown links

    /// `range` holds the whole `[label](destination)` or `![alt](destination)`. Only the destination's path
    /// changes, percent-encoded like a link Obsidian writes. One between `<` and `>` keeps its spaces.
    private func markdownEdit(_ range: Range<String.Index>, link: IndexedLink, in text: String, from notePath: String, to newNotePath: String) -> Edit? {
        guard let file = brokenTarget(of: link, from: notePath, to: newNotePath),
              let pathRange = Self.writtenPath(link.target, inLinkAt: range, of: text) else { return nil }

        let isAngled = pathRange.lowerBound > text.startIndex && text[text.index(before: pathRange.lowerBound)] == "<"
        let path = target(for: file, replacing: link.target.removingPercentEncoding ?? link.target, from: newNotePath)
        let written = isAngled
            ? path.replacingOccurrences(of: "<", with: "%3C").replacingOccurrences(of: ">", with: "%3E")
            : LinkFormatter.encoded(path)
        return Edit(range: pathRange, text: written)
    }

    /// Where `path` is written in the link at `range`. The parser gives only the whole link's range, and a label
    /// can hold anything, so this looks for `](` from the end. Nil when the link's text doesn't hold the path as
    /// the parser read it, as for a reference link or a path with backslash escapes: that link stays as written.
    private static func writtenPath(_ path: String, inLinkAt range: Range<String.Index>, of text: String) -> Range<String.Index>? {
        let link = text[range]
        var searchEnd = link.endIndex
        while let opener = link.range(of: "](", options: .backwards, range: link.startIndex..<searchEnd) {
            searchEnd = opener.lowerBound
            var start = opener.upperBound
            while start < link.endIndex, link[start].isWhitespace {
                start = link.index(after: start)
            }
            if start < link.endIndex, link[start] == "<" {
                start = link.index(after: start)
            }
            guard link[start...].hasPrefix(path) else { continue }
            let end = link.index(start, offsetBy: path.count)
            if end == link.endIndex || "#)> \t\n".contains(link[end]) {
                return start..<end
            }
        }
        return nil
    }
}
