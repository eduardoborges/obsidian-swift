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
        // A table in a callout or quote has its rows after the quote marks.
        let inTable = nsText.substring(with: NSRange(location: lineStart, length: lineEnd - lineStart))
            .drop { $0 == " " || $0 == "\t" || $0 == ">" }.first == "|"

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

    /// What a text or list property's field asks for, as in Obsidian's properties panel: a value that starts with
    /// `[[` looks for what the link can point to, up to the caret or the `]]` that closes it, whichever comes first.
    /// The context takes in the whole value, which a pick replaces with the link.
    public static func propertyLinkContext(in text: String, caret: Int) -> LinkCompletionContext? {
        guard text.hasPrefix("[[") else { return nil }
        let nsText = text as NSString
        let close = nsText.range(of: "]]", range: NSRange(location: 2, length: nsText.length - 2)).location
        let end = max(2, min(close == NSNotFound ? nsText.length : close, caret))
        let inner = nsText.substring(with: NSRange(location: 2, length: end - 2))
        guard !inner.contains(where: { $0 == "[" || $0 == "]" || $0 == "|" }) else { return nil }
        return LinkCompletionContext(kind: kind(of: inner[...]), range: NSRange(location: 0, length: nsText.length))
    }

    /// Whether the editor's list for `context`, with the caret at `caret` in `text`, starts with its first row
    /// selected. As in Obsidian, it starts with none when the text between `[[` and the caret is empty, `#` or `^`, so
    /// Return can't pick a row nobody chose.
    public static func editorListSelectsFirstRow(for context: LinkCompletionContext, in text: String, caret: Int) -> Bool {
        guard !context.isTag else { return true }
        let queryStart = context.range.location + (context.isEmbed ? 3 : 2)
        let nsText = text as NSString
        guard queryStart <= caret, caret <= nsText.length else { return true }
        let typed = nsText.substring(with: NSRange(location: queryStart, length: caret - queryStart))
        return !["", "#", "^"].contains(typed)
    }

    /// Whether the list for a text or list property's field holding `text` starts with its first row selected. As in
    /// Obsidian, a bare `[[` and a link to a block (`[[^`, `[[^^`) start with no row selected, so Return can't pick
    /// one nobody chose.
    public static func propertyLinkListSelectsFirstRow(for text: String) -> Bool {
        text != "[[" && !text.hasPrefix("[[^")
    }

    /// What the tags property's field asks for: the tag typed so far, with or without its `#`. The context takes in
    /// the whole field.
    public static func propertyTagContext(in text: String) -> LinkCompletionContext? {
        let query = text.hasPrefix("#") ? String(text.dropFirst()) : text
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return LinkCompletionContext(kind: .tag(query: query), range: NSRange(location: 0, length: (text as NSString).length))
    }

    /// `[[`, then the query up to the caret with no `]`, `[` or `|` in it.
    private static func linkContext(before: String, after: String, lineStart: Int, inTable: Bool) -> LinkCompletionContext? {
        guard let open = before.range(of: "[[", options: .backwards) else { return nil }
        var inner = before[open.upperBound...]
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
        } else if rest.first == "|" || rest.first == "#", closesLater(rest.dropFirst()) {
            ending = .continued
            end += tail.utf16.count
            // A table writes the `|` before the display text as `\|`, and the backslash stays with it.
            if rest.first == "|", (tail.isEmpty ? inner : tail).last == "\\" {
                end -= 1
                if tail.isEmpty {
                    inner = inner.dropLast()
                }
            }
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

    /// Whether a `]]` closes the link further on the line, before another link starts. A `#` or `|` with none after
    /// it, as in a tag or a table cell later on the line, isn't part of this link.
    private static func closesLater(_ text: Substring) -> Bool {
        guard let close = text.range(of: "]]") else { return false }
        return !text[..<close.lowerBound].contains("[")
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
        InlineScanner.isTagCharacter(character)
    }

    /// An odd number of backticks before `offset` on the line leaves it inside inline code.
    private static func isInInlineCode(_ line: String, at offset: Int) -> Bool {
        let prefix = (line as NSString).substring(to: max(0, min(offset, (line as NSString).length)))
        return prefix.count { $0 == "`" } % 2 == 1
    }
}

// MARK: Insertion

extension LinkCompletionContext {
    /// The edit a pick makes in `text`, the note at `notePath`. `formatter` writes the link as it writes any new
    /// link, and the caret goes after it. A tag gets a space after it, as in Obsidian, unless one follows already.
    /// - Parameter blockID: The id a block without one gets. The caller writes it into the block's note as well.
    public func insertion(of suggestion: LinkSuggestion, in text: String, formatter: LinkFormatter, notePath: String, blockID: String? = nil) -> TextEdit {
        let replacement: String
        switch suggestion.kind {
        case .tag(let tag, _):
            let nsText = text as NSString
            let next = NSMaxRange(range) < nsText.length ? nsText.substring(with: NSRange(location: NSMaxRange(range), length: 1)) : ""
            replacement = "#" + tag + (next == " " || next == "\t" ? "" : " ")
        case .file(let file):
            replacement = link(to: file, subpath: nil, alias: nil, formatter: formatter, notePath: notePath)
        case .alias(let alias, let file):
            replacement = link(to: file, subpath: nil, alias: alias, formatter: formatter, notePath: notePath)
        case .heading(let heading, let file):
            replacement = link(to: file, subpath: LinkCompletion.subpath(forHeading: heading.written), alias: nil, formatter: formatter, notePath: notePath)
        case .block(let block, let file):
            replacement = link(to: file, subpath: "^" + (block.id ?? blockID ?? ""), alias: nil, formatter: formatter, notePath: notePath)
        }
        return TextEdit(range: range, replacement: replacement, caret: range.location + (replacement as NSString).length)
    }

    /// The whole link, or, when the link goes on with its own `#heading` or `|alias]]`, only what comes before those.
    private func link(to file: VaultItem, subpath: String?, alias: String?, formatter: LinkFormatter, notePath: String) -> String {
        guard ending == .continued else {
            return formatter.link(to: file, from: notePath, subpath: subpath, alias: alias, isEmbed: isEmbed, inTable: inTable)
        }
        let isOwnNote = subpath != nil && LinkResolver.normalized(file.path) == LinkResolver.normalized(notePath)
        let target = isOwnNote ? "" : formatter.target(for: file, from: notePath)
        return (isEmbed ? "![[" : "[[") + target + (subpath.map { "#" + $0 } ?? "")
    }
}

extension LinkCompletionContext {
    /// What a property's field holds once `suggestion` is picked there: the whole link, or the tag without its `#`.
    /// Obsidian writes a wikilink in a property whatever the Files and links settings say, so `formatter` should
    /// too.
    public func propertyValue(of suggestion: LinkSuggestion, in text: String, formatter: LinkFormatter, notePath: String, blockID: String? = nil) -> String {
        if case .tag(let tag, _) = suggestion.kind {
            return tag
        }
        return insertion(of: suggestion, in: text, formatter: formatter, notePath: notePath, blockID: blockID).replacement
    }
}

extension LinkCompletion {
    /// A property's value with a link still open, as `[[New idea`, closed the way Obsidian closes it when Return
    /// finds nothing to pick.
    public static func closingPropertyLink(_ text: String) -> String {
        text.hasPrefix("[[") && !text.hasSuffix("]]") ? text + "]]" : text
    }

    /// The subpath a link writes for a heading, from the heading as the note writes it. `#`, `|`, `^`, `[`, `]` and
    /// `\` would end or break the link, so they become spaces. Links read punctuation in a heading as a space, so
    /// the link still finds it.
    static func subpath(forHeading heading: String) -> String {
        heading.map { "#|^[]\\".contains($0) ? " " : String($0) }.joined()
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }
}
