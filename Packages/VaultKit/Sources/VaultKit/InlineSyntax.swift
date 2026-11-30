import Foundation

/// `[[target#heading|alias]]`, or `![[target]]` when embedded.
public struct WikiLink: Equatable, Hashable, Sendable {
    public let target: String
    /// Everything after the first `#`, as written: `Plan#Week 1` or `^summary`. `subpath` reads it.
    public let heading: String?
    public let alias: String?
    public let isEmbed: Bool

    public init(target: String, heading: String? = nil, alias: String? = nil, isEmbed: Bool = false) {
        self.target = target
        self.heading = heading
        self.alias = alias
        self.isEmbed = isEmbed
    }

    /// A link written as plain text, as a Mermaid node's text is: `Note`, `Note#Heading` or `Note|alias`.
    public init(linkText: String) {
        self.init(inner: linkText[...], isEmbed: false)
    }

    /// Parses what sits between the brackets.
    init(inner: Substring, isEmbed: Bool) {
        var (destination, alias) = inner.splitOnce("|")
        // Inside a table the pipe is escaped, `[[Note\|alias]]`, so the table doesn't split the cell there.
        if alias != nil, destination.hasSuffix("\\") {
            destination = destination.dropLast()
        }
        let (target, heading) = destination.splitOnce("#")
        self.init(
            target: target.trimmingCharacters(in: .whitespaces),
            heading: heading?.trimmingCharacters(in: .whitespaces),
            alias: alias?.trimmingCharacters(in: .whitespaces),
            isEmbed: isEmbed
        )
    }

    /// What reading view shows: the alias, or the target and its subpath, as in `Note › Plan › Week 1`.
    /// An image's size isn't an alias.
    public var displayText: String {
        if let alias, !alias.isEmpty, size == nil { return alias }
        guard let subpath else { return target }
        return target.isEmpty ? subpath.displayText : "\(target) › \(subpath.displayText)"
    }
}

public struct InlineMatch: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case wikiLink(WikiLink)
        /// The tag without `#`.
        case tag(String)
        /// `https://x.com` or `www.x.com` in plain text.
        case url(BareURL)
    }

    public let range: Range<String.Index>
    public let kind: Kind
}

/// Finds Obsidian syntax that CommonMark doesn't know: wikilinks, embeds, tags and bare URLs.
public enum InlineScanner {
    public static func matches(in text: String) -> [InlineMatch] {
        let links = text.matches(of: wikiLinkPattern).map { match in
            InlineMatch(
                range: match.range,
                kind: .wikiLink(WikiLink(inner: match.output.inner, isEmbed: match.output.bang != nil))
            )
        }

        let tags = text.matches(of: tagPattern).compactMap { match -> InlineMatch? in
            let range = match.range
            let isAtWordStart = range.lowerBound == text.startIndex
                || text[text.index(before: range.lowerBound)].isWhitespace
            let isInsideLink = links.contains { $0.range.overlaps(range) }
            guard isAtWordStart, !isInsideLink else { return nil }

            let name = String(match.output.name)
            // A tag needs at least one non-digit: `#2026` is not a tag.
            guard name.contains(where: { !$0.isNumber }) else { return nil }
            return InlineMatch(range: range, kind: .tag(name))
        }

        let urls = BareURL.matches(in: text).filter { url in
            !links.contains { $0.range.overlaps(url.range) } && !tags.contains { $0.range.overlaps(url.range) }
        }

        return (links + tags + urls).sorted { $0.range.lowerBound < $1.range.lowerBound }
    }

    public enum Piece: Equatable, Sendable {
        case text(String)
        case match(InlineMatch.Kind)
    }

    /// The text split into plain runs and matches, in order. A URL inside `html`, as in an attribute, stays text.
    public static func pieces(of text: String, html: [Range<String.Index>] = []) -> [Piece] {
        var pieces: [Piece] = []
        var cursor = text.startIndex
        for match in matches(in: text) {
            if case .url = match.kind, html.contains(where: { $0.overlaps(match.range) }) { continue }
            if cursor < match.range.lowerBound {
                pieces.append(.text(String(text[cursor..<match.range.lowerBound])))
            }
            pieces.append(.match(match.kind))
            cursor = match.range.upperBound
        }
        if cursor < text.endIndex {
            pieces.append(.text(String(text[cursor...])))
        }
        return pieces
    }

    nonisolated(unsafe) private static let wikiLinkPattern = /(?<bang>!)?\[\[(?<inner>[^\[\]\n]+?)\]\]/
    nonisolated(unsafe) private static let tagPattern = /#(?<name>[\p{L}\p{N}_\/-]+)/
}

extension Substring {
    func splitOnce(_ separator: Character) -> (Substring, Substring?) {
        guard let separatorIndex = firstIndex(of: separator) else { return (self, nil) }
        return (self[..<separatorIndex], self[index(after: separatorIndex)...])
    }
}
