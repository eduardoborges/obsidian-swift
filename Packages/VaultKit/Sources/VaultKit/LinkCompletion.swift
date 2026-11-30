import Foundation

/// What the text before the caret asks Obsidian's link suggester for, and the text a pick replaces.
public struct LinkCompletionContext: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// `[[query`: files and aliases.
        case file(query: String)
        /// `[[Note#query`, or `[[#query` for the note being edited, whose `target` is empty.
        case heading(target: String, query: String)
        /// `[[Note#^query`, or `[[#^query` and `[[^query` for the note being edited, whose `target` is empty.
        case block(target: String, query: String)
        /// `[[##query`: headings in every note.
        case vaultHeading(query: String)
        /// `[[^^query`: blocks in every note.
        case vaultBlock(query: String)
        /// `#query`, a tag being typed.
        case tag(query: String)
    }

    /// What follows the replaced text on the line.
    public enum Ending: Equatable, Sendable {
        /// Nothing closes the link yet, so a pick writes it whole.
        case open
        /// The replaced text takes in the `]]` that closed the link, so a pick writes it whole without doubling it.
        case closed
        /// The link goes on after the replaced text with its `#heading` or `|alias` and `]]`, so a pick writes only
        /// what comes before those.
        case continued
    }

    public let kind: Kind
    /// `![[`, which embeds what it links.
    public let isEmbed: Bool
    /// In UTF-16 units: from `[[`, `![[` or `#` through the caret, and on through the rest of the link's target or
    /// the tag when the caret sits inside one.
    public let range: NSRange
    public let ending: Ending
    /// The line is a table row, where a link's `|` needs a backslash.
    public let inTable: Bool

    public init(kind: Kind, isEmbed: Bool = false, range: NSRange, ending: Ending = .open, inTable: Bool = false) {
        self.kind = kind
        self.isEmbed = isEmbed
        self.range = range
        self.ending = ending
        self.inTable = inTable
    }

    public var isTag: Bool {
        if case .tag = kind { true } else { false }
    }
}

/// Finds what the link suggester should offer from the text and the caret, as Obsidian's editor does while you type
/// `[[` or a tag.
public enum LinkCompletion {
    /// Nil when the caret isn't in a link being typed or in a tag. A typed `|` ends the suggestions, and so does
    /// anything in code or in the frontmatter, which `isInCode` tells from a UTF-16 location.
    public static func context(in text: String, caret: Int, isInCode: (Int) -> Bool) -> LinkCompletionContext? {
        let nsText = text as NSString
        guard caret >= 0, caret <= nsText.length else { return nil }
        var lineStart = 0
        var lineEnd = 0
        nsText.getLineStart(&lineStart, end: nil, contentsEnd: &lineEnd, for: NSRange(location: caret, length: 0))
        let before = nsText.substring(with: NSRange(location: lineStart, length: caret - lineStart))
        let after = nsText.substring(with: NSRange(location: caret, length: lineEnd - caret))
        let inTable = nsText.substring(with: NSRange(location: lineStart, length: lineEnd - lineStart))
            .drop { $0 == " " || $0 == "\t" }.first == "|"

        if let link = linkContext(before: before, after: after, lineStart: lineStart, inTable: inTable) {
            return isInCode(link.range.location) || isInInlineCode(before, at: link.range.location - lineStart) ? nil : link
        }
        if let tag = tagContext(before: before, after: after, lineStart: lineStart, inTable: inTable) {
            return isInCode(tag.range.location) || isInInlineCode(before, at: tag.range.location - lineStart) ? nil : tag
        }
        return nil
    }

    /// Works out code from the text alone, for callers without the editor's analysis at hand.
    public static func context(in text: String, caret: Int) -> LinkCompletionContext? {
        let preview = LivePreview.analyze(text)
        return context(in: text, caret: caret, isInCode: preview.isInsideCode)
    }

    /// `[[`, then the query up to the caret with no `]`, `[` or `|` in it.
    private static func linkContext(before: String, after: String, lineStart: Int, inTable: Bool) -> LinkCompletionContext? {
        guard let open = before.range(of: "[[", options: .backwards) else { return nil }
        let inner = before[open.upperBound...]
        guard !inner.contains(where: { $0 == "[" || $0 == "]" || $0 == "|" }) else { return nil }
        let isEmbed = before[..<open.lowerBound].last == "!"
        let start = (isEmbed ? before.index(before: open.lowerBound) : open.lowerBound).utf16Offset(in: before)
        let caret = (before as NSString).length

        // The rest of the target when the caret sits inside a link, as after clicking into `[[Old name]]`.
        let tail = after.prefix { !"[]|#^".contains($0) }
        let rest = after.dropFirst(tail.count)
        let ending: LinkCompletionContext.Ending
        var end = caret
        if rest.hasPrefix("]]") {
            ending = .closed
            end += tail.utf16.count + 2
        } else if rest.first == "|" || rest.first == "#" {
            ending = .continued
            end += tail.utf16.count
        } else {
            ending = .open
        }

        return LinkCompletionContext(
            kind: kind(of: inner),
            isEmbed: isEmbed,
            range: NSRange(location: lineStart + start, length: end - start),
            ending: ending,
            inTable: inTable
        )
    }

    private static func kind(of inner: Substring) -> LinkCompletionContext.Kind {
        if inner.hasPrefix("##") {
            return .vaultHeading(query: String(inner.dropFirst(2)))
        }
        if inner.hasPrefix("^^") {
            return .vaultBlock(query: String(inner.dropFirst(2)))
        }
        if inner.hasPrefix("^") {
            return .block(target: "", query: String(inner.dropFirst()))
        }
        let (target, subpath) = inner.splitOnce("#")
        guard let subpath else { return .file(query: String(inner)) }
        let note = target.trimmingCharacters(in: .whitespaces)
        if subpath.hasPrefix("^") {
            return .block(target: note, query: String(subpath.dropFirst()))
        }
        return .heading(target: note, query: String(subpath))
    }

    /// `#` at the start of a word, then at least one character a tag can hold, up to the caret. `# ` and `##` start
    /// headings, and a `#` inside a word, as in a web address, isn't a tag.
    private static func tagContext(before: String, after: String, lineStart: Int, inTable: Bool) -> LinkCompletionContext? {
        let query = before.reversed().prefix(while: isTagCharacter)
        guard !query.isEmpty else { return nil }
        let hashIndex = before.index(before.endIndex, offsetBy: -query.count - 1, limitedBy: before.startIndex)
        guard let hashIndex, before[hashIndex] == "#" else { return nil }
        guard hashIndex == before.startIndex || before[before.index(before: hashIndex)].isWhitespace else { return nil }

        let start = hashIndex.utf16Offset(in: before)
        let tail = after.prefix(while: isTagCharacter)
        let end = (before as NSString).length + tail.utf16.count
        return LinkCompletionContext(
            kind: .tag(query: String(query.reversed())),
            range: NSRange(location: lineStart + start, length: end - start),
            inTable: inTable
        )
    }

    /// The characters `InlineScanner` reads as part of a tag.
    static func isTagCharacter(_ character: Character) -> Bool {
        character.isLetter || character.isNumber || character == "_" || character == "/" || character == "-"
    }

    /// An odd number of backticks before `offset` on the line leaves it inside inline code.
    private static func isInInlineCode(_ line: String, at offset: Int) -> Bool {
        let prefix = (line as NSString).substring(to: max(0, min(offset, (line as NSString).length)))
        return prefix.count { $0 == "`" } % 2 == 1
    }
}
