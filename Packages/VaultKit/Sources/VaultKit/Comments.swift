import Foundation
import Markdown

/// Obsidian's `%%comments%%`, which reading view leaves out and the editor shows dimmed.
enum Comments {
    /// Every comment in `text` from `start`, which has to be where a line starts, with its `%%` marks.
    /// `%%inline%%` closes on its own line, or it's just text. A line that starts with `%%`, after any
    /// indentation, quote marks and list marker, and holds no other `%`, opens a block that ends at the next
    /// `%%`, blank lines and all, and runs to the end when nothing closes it. As in Obsidian, one that opens in one
    /// of `listItems` ends with the item when nothing in the item closes it. A `%%` that starts inside `code` is
    /// literal, and so is one after a backslash.
    static func ranges(
        in text: String, from start: String.Index, code: [Range<String.Index>], listItems: [Range<String.Index>] = []
    ) -> [Range<String.Index>] {
        let scalars = text.unicodeScalars
        var comments: [Range<String.Index>] = []
        var nextCode = 0
        // Only asked about places further along the text each time.
        func isCode(_ index: String.Index) -> Bool {
            while nextCode < code.count, code[nextCode].upperBound <= index {
                nextCode += 1
            }
            return nextCode < code.count && code[nextCode].lowerBound <= index
        }
        func opensComment(at index: String.Index) -> Bool {
            index < scalars.endIndex && scalars[index] == "%"
                && scalars.index(after: index) < scalars.endIndex && scalars[scalars.index(after: index)] == "%"
                && !isCode(index)
        }

        var lineStart = start
        while lineStart < scalars.endIndex {
            var index = contentStart(ofLineAt: lineStart, in: scalars)
            if opensComment(at: index), opensBlock(at: index, in: scalars) {
                let item = listItems.filter { $0.contains(index) }.max { $0.lowerBound < $1.lowerBound }
                let limit = item?.upperBound ?? scalars.endIndex
                let end = closingEnd(in: scalars, after: index, withinLine: false, before: limit) ?? limit
                comments.append(index..<end)
                index = end
            }

            // The rest of the line, which a block comment may have ended on.
            while index < scalars.endIndex, !isLineBreak(scalars[index]) {
                if scalars[index] == "\\", !isCode(index) {
                    let next = scalars.index(after: index)
                    index = next < scalars.endIndex && asciiPunctuation.contains(scalars[next]) ? scalars.index(after: next) : next
                } else if opensComment(at: index), let end = closingEnd(in: scalars, after: index, withinLine: true) {
                    comments.append(index..<end)
                    index = end
                } else {
                    index = scalars.index(after: index)
                }
            }
            lineStart = index < scalars.endIndex ? lineEnd(after: index, in: scalars) : index
        }
        return comments
    }

    /// The text without its comments. Their line breaks stay, so every line keeps its number. Each line a comment
    /// covers also keeps its indentation and `>` marks, up to what the comment's first line has before `%%`, so
    /// the blank lines left behind don't end the quote, callout or list item the comment sits in.
    static func removing(_ comments: [Range<String.Index>], from text: String) -> String {
        let scalars = text.unicodeScalars
        var kept = String.UnicodeScalarView()
        var cursor = scalars.startIndex
        for comment in comments {
            kept.append(contentsOf: scalars[cursor..<comment.lowerBound])
            let container = scalars[lineStart(before: comment.lowerBound, in: scalars)..<comment.lowerBound]
            let depth = container.filter { $0 == ">" }.count
            var index = comment.lowerBound
            while index < comment.upperBound {
                let scalar = scalars[index]
                index = scalars.index(after: index)
                guard isLineBreak(scalar) else { continue }
                kept.append(scalar)
                if scalar == "\r", index < comment.upperBound, scalars[index] == "\n" {
                    kept.append("\n")
                    index = scalars.index(after: index)
                }
                var length = 0
                var marks = 0
                while length < container.count, index < comment.upperBound {
                    let next = scalars[index]
                    guard next == " " || next == "\t" || (next == ">" && marks < depth) else { break }
                    if next == ">" { marks += 1 }
                    kept.append(next)
                    length += 1
                    index = scalars.index(after: index)
                }
            }
            cursor = comment.upperBound
        }
        kept.append(contentsOf: scalars[cursor...])
        return String(kept)
    }

    private static func lineStart(before index: String.Index, in scalars: String.UnicodeScalarView) -> String.Index {
        var start = index
        while start > scalars.startIndex, !isLineBreak(scalars[scalars.index(before: start)]) {
            start = scalars.index(before: start)
        }
        return start
    }

    /// Where the code blocks and inline code spans in `markup` are, where `%%` is literal.
    static func codeRanges(in markup: Markup, map: SourceMap) -> [Range<String.Index>] {
        if markup is CodeBlock || markup is InlineCode {
            return markup.range.flatMap(map.range(of:)).map { [$0] } ?? []
        }
        guard markup.childrenHaveSourceRanges else { return [] }
        return markup.children.flatMap { codeRanges(in: $0, map: map) }
    }

    /// Where the list items in `markup` are, inner ones included.
    static func listItemRanges(in markup: Markup, map: SourceMap) -> [Range<String.Index>] {
        guard markup.childrenHaveSourceRanges else { return [] }
        return markup.children.flatMap { child in
            let own = child is ListItem ? child.range.flatMap(map.range(of:)).map { [$0] } ?? [] : []
            return own + listItemRanges(in: child, map: map)
        }
    }

    // MARK: Lines

    /// Whether the `%%` at `opening`, where a line's text starts, opens a block comment. As in Obsidian, it doesn't
    /// when the rest of its line holds another `%`, as `%%note%%` or `%% 50% done` do.
    static func opensBlock(at opening: String.Index, in scalars: String.UnicodeScalarView) -> Bool {
        var index = scalars.index(opening, offsetBy: 2)
        while index < scalars.endIndex, !isLineBreak(scalars[index]) {
            if scalars[index] == "%" { return false }
            index = scalars.index(after: index)
        }
        return true
    }

    /// Past the `%%` that closes a comment opened at `opening`, or nil when there's none before `limit`.
    private static func closingEnd(
        in scalars: String.UnicodeScalarView, after opening: String.Index, withinLine: Bool, before limit: String.Index? = nil
    ) -> String.Index? {
        let limit = limit ?? scalars.endIndex
        var index = scalars.index(opening, offsetBy: 2)
        while index < limit {
            let scalar = scalars[index]
            if withinLine, isLineBreak(scalar) { return nil }
            let next = scalars.index(after: index)
            if scalar == "%", next < limit, scalars[next] == "%" {
                return scalars.index(after: next)
            }
            index = next
        }
        return nil
    }

    /// Where a line's text starts, past indentation, quote marks and a list marker.
    private static func contentStart(ofLineAt lineStart: String.Index, in scalars: String.UnicodeScalarView) -> String.Index {
        var index = lineStart
        func skip(while predicate: (Unicode.Scalar) -> Bool) {
            while index < scalars.endIndex, predicate(scalars[index]) {
                index = scalars.index(after: index)
            }
        }
        skip { $0 == " " || $0 == "\t" || $0 == ">" }
        let markerStart = index
        if index < scalars.endIndex, "-*+".unicodeScalars.contains(scalars[index]) {
            index = scalars.index(after: index)
        } else {
            skip { ("0"..."9").contains($0) }
            if index > markerStart, index < scalars.endIndex, scalars[index] == "." || scalars[index] == ")" {
                index = scalars.index(after: index)
            } else {
                index = markerStart
            }
        }
        // A marker needs a space after it, or it's just text.
        if index > markerStart, index < scalars.endIndex, scalars[index] != " ", scalars[index] != "\t" {
            index = markerStart
        }
        skip { $0 == " " || $0 == "\t" }
        return index
    }

    /// Where the next line starts after the line break at `index`. CRLF counts as one.
    private static func lineEnd(after index: String.Index, in scalars: String.UnicodeScalarView) -> String.Index {
        let next = scalars.index(after: index)
        if scalars[index] == "\r", next < scalars.endIndex, scalars[next] == "\n" {
            return scalars.index(after: next)
        }
        return next
    }

    /// What a backslash escapes in CommonMark.
    private static let asciiPunctuation = Set("!\"#$%&'()*+,-./:;<=>?@[\\]^_`{|}~".unicodeScalars)

    private static func isLineBreak(_ scalar: Unicode.Scalar) -> Bool {
        scalar == "\n" || scalar == "\r"
    }
}

extension ParsedNote {
    /// The note's comments, past its frontmatter. A `%%` inside a formula is literal, as in code.
    func comments() -> [Range<String.Index>] {
        guard text.contains("%%") else { return [] }
        let start = frontmatter?.blockRange.upperBound ?? text.startIndex
        let literal = (Comments.codeRanges(in: document, map: map) + math.map(\.range)).sorted { $0.lowerBound < $1.lowerBound }
        return Comments.ranges(in: text, from: start, code: literal, listItems: Comments.listItemRanges(in: document, map: map))
    }

    /// The comments of a note parsed without `readsMath`. A `%%` inside a formula is text, and only a parse that
    /// reads formulas knows where the formulas are, so a note that may hold both gets parsed again. That parse
    /// blanks the formulas out of its tree, so everything else still comes from this one.
    func commentsOutsideFormulas() -> [Range<String.Index>] {
        guard text.contains("%%") else { return [] }
        return text.contains("$") ? ParsedNote(text, readsMath: true).comments() : comments()
    }
}

/// Comments in the order they come, which never overlap, so a lookup is a binary search.
struct CommentRanges<Bound: Comparable> {
    let ranges: [Range<Bound>]

    /// Whether a comment holds all of `range`.
    func contains(_ range: Range<Bound>) -> Bool {
        guard let comment = last(startingAtOrBefore: range.lowerBound) else { return false }
        return range.upperBound <= comment.upperBound
    }

    /// Whether a comment holds the character at `location`.
    func holds(_ location: Bound) -> Bool {
        comment(holding: location) != nil
    }

    /// The comment that holds the character at `location`.
    func comment(holding location: Bound) -> Range<Bound>? {
        guard let comment = last(startingAtOrBefore: location), location < comment.upperBound else { return nil }
        return comment
    }

    /// Whether `location` is inside a comment, past its first character.
    func isInside(_ location: Bound) -> Bool {
        guard let comment = last(startingAtOrBefore: location) else { return false }
        return comment.lowerBound < location && location < comment.upperBound
    }

    private func last(startingAtOrBefore location: Bound) -> Range<Bound>? {
        var low = 0
        var high = ranges.count
        while low < high {
            let middle = (low + high) / 2
            if ranges[middle].lowerBound <= location {
                low = middle + 1
            } else {
                high = middle
            }
        }
        return low > 0 ? ranges[low - 1] : nil
    }
}

extension Array {
    /// Removes the elements from `start` on that match.
    mutating func removeAll(from start: Int, where shouldBeRemoved: (Element) -> Bool) {
        guard start < count else { return }
        replaceSubrange(start..., with: self[start...].filter { !shouldBeRemoved($0) })
    }
}
