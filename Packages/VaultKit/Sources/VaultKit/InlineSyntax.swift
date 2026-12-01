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
        return target.isEmpty ? subpath.displayText : target + LinkSubpath.separator + subpath.displayText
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
    /// With `readsEscapes`, a backslash right before `[[` makes the brackets text, as `\[[Note]]` is in the source.
    /// Reading view's text has lost those backslashes, so it says where they were instead (see `pieces`).
    public static func matches(in text: String, readsEscapes: Bool = true) -> [InlineMatch] {
        let links = text.matches(of: wikiLinkPattern).compactMap { match -> InlineMatch? in
            if readsEscapes, isEscaped(match.range.lowerBound, in: text) { return nil }
            return InlineMatch(
                range: match.range,
                kind: .wikiLink(WikiLink(inner: match.output.inner, isEmbed: match.output.bang != nil))
            )
        }

        let tags = tagRanges(in: text).compactMap { range -> InlineMatch? in
            guard !links.contains(where: { $0.range.overlaps(range) }) else { return nil }
            let name = String(text[text.index(after: range.lowerBound)..<range.upperBound])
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

    /// The text split into plain runs and matches, in order. A URL or tag inside `html`, as in an attribute like
    /// `style="color: #f00"`, stays text, and so does a tag or wikilink whose `#` or first `[` is at one of the
    /// `escaped` places: a backslash was before it.
    public static func pieces(of text: String, html: [Range<String.Index>] = [], escaped: [String.Index] = []) -> [Piece] {
        rangedPieces(of: text, html: html, escaped: escaped).map(\.piece)
    }

    /// `pieces(of:html:escaped:)`, with where each one is in `text`.
    static func rangedPieces(of text: String, html: [Range<String.Index>] = [], escaped: [String.Index] = [])
        -> [(range: Range<String.Index>, piece: Piece)] {
        var pieces: [(range: Range<String.Index>, piece: Piece)] = []
        var cursor = text.startIndex
        for match in matches(in: text, readsEscapes: false) {
            switch match.kind {
            case .url, .tag:
                if html.contains(where: { $0.overlaps(match.range) }) { continue }
            case .wikiLink:
                break
            }
            if escaped.contains(match.range.lowerBound) { continue }
            if cursor < match.range.lowerBound {
                pieces.append((cursor..<match.range.lowerBound, .text(String(text[cursor..<match.range.lowerBound]))))
            }
            pieces.append((match.range, .match(match.kind)))
            cursor = match.range.upperBound
        }
        if cursor < text.endIndex {
            pieces.append((cursor..<text.endIndex, .text(String(text[cursor...]))))
        }
        return pieces
    }

    /// Whether an odd number of backslashes comes right before `index`.
    static func isEscaped(_ index: String.Index, in text: String) -> Bool {
        let before = text.unicodeScalars[..<index].reversed().prefix { $0 == "\\" }
        return before.count % 2 == 1
    }

    /// Whether a tag can hold `character`. Obsidian documents letters, numbers, `_`, `-`, `/` and "commonly accepted
    /// Unicode characters, including emojis and other symbols". Punctuation, as in `#tag.` or `#tag’s`, ends a tag.
    public static func isTagCharacter(_ character: Character) -> Bool {
        if character.isASCII {
            return character.isLetter || character.isNumber || character == "_" || character == "/" || character == "-"
        }
        guard !character.isWhitespace, !character.isPunctuation else { return false }
        return character.isLetter || character.isNumber || character.isSymbol
            || character.unicodeScalars.contains { $0.properties.isEmojiPresentation }
    }

    /// Each `#` at the start of a word with the tag characters after it.
    private static func tagRanges(in text: String) -> [Range<String.Index>] {
        var ranges: [Range<String.Index>] = []
        let utf8 = text.utf8
        var hash = utf8.firstIndex(of: UInt8(ascii: "#"))
        while let index = hash {
            // A `#` that starts a longer character, as the keycap #️⃣ does, isn't a tag's.
            let isAtWordStart = text[index] == "#" && (index == text.startIndex || text[text.index(before: index)].isWhitespace)
            let nameStart = text.index(after: index)
            let nameEnd = text[nameStart...].firstIndex { !isTagCharacter($0) } ?? text.endIndex
            if isAtWordStart, nameEnd > nameStart {
                ranges.append(index..<nameEnd)
            }
            hash = utf8[(nameEnd > nameStart ? nameEnd : nameStart)...].firstIndex(of: UInt8(ascii: "#"))
        }
        return ranges
    }

    nonisolated(unsafe) private static let wikiLinkPattern = /(?<bang>!)?\[\[(?<inner>[^\[\]\n]+?)\]\]/
}

extension Substring {
    func splitOnce(_ separator: Character) -> (Substring, Substring?) {
        guard let separatorIndex = firstIndex(of: separator) else { return (self, nil) }
        return (self[..<separatorIndex], self[index(after: separatorIndex)...])
    }
}
