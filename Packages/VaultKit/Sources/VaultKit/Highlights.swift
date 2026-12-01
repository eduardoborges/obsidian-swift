import Foundation
import Markdown

/// The colors of a `==highlight==`. Obsidian documents six, picked by a colored circle right after the opening `==`,
/// and its theme's own color without one. It takes the square of the same color too, and goes by the emoji's first
/// code point, so a variation selector after it doesn't matter.
public enum HighlightColor: String, Equatable, Hashable, Sendable, CaseIterable {
    case plain, red, orange, yellow, green, blue, purple

    init?(emoji: Character) {
        switch emoji.unicodeScalars.first {
        case "🔴", "🟥": self = .red
        case "🟠", "🟧": self = .orange
        case "🟡", "🟨": self = .yellow
        case "🟢", "🟩": self = .green
        case "🔵", "🟦": self = .blue
        case "🟣", "🟪": self = .purple
        default: return nil
        }
    }
}

/// Obsidian's `==highlights==`, which CommonMark doesn't know. A pair of `==` marks one: the opening one has text
/// right after it and the closing one text right before it. A run of `=` that isn't two long is text, and so is a
/// mark that nothing pairs with. An opening mark that another one follows before any closing mark stays text.
enum Highlights {
    struct Pair: Equatable {
        /// `==`, and the color's emoji when there is one.
        let opening: Range<String.Index>
        let closing: Range<String.Index>
        let color: HighlightColor

        var content: Range<String.Index> { opening.upperBound..<closing.lowerBound }
        var whole: Range<String.Index> { opening.lowerBound..<closing.upperBound }
    }

    /// The highlights in `range` of `text`. `allows` says whether a mark may sit at a place, which code, links and
    /// the like rule out.
    static func pairs(in text: String, range: Range<String.Index>, allows: (Range<String.Index>) -> Bool) -> [Pair] {
        var pairs: [Pair] = []
        var open: Range<String.Index>?
        for mark in marks(in: text, range: range) where allows(mark) {
            let before = mark.lowerBound > range.lowerBound ? text[text.index(before: mark.lowerBound)] : nil
            let after = mark.upperBound < range.upperBound ? text[mark.upperBound] : nil
            if let opening = open, let before, !before.isWhitespace {
                let emoji = opening.upperBound..<text.index(after: opening.upperBound)
                let color = allows(emoji) ? HighlightColor(emoji: text[opening.upperBound]) : nil
                let start = color == nil ? opening : opening.lowerBound..<emoji.upperBound
                if start.upperBound < mark.lowerBound {
                    pairs.append(Pair(opening: start, closing: mark, color: color ?? .plain))
                    open = nil
                    continue
                }
                // `==🔴==` stays text, and its opening mark can't pair with a later one.
                open = nil
            }
            if let after, !after.isWhitespace {
                open = mark
            }
        }
        return pairs
    }

    /// Every run of exactly two `=` in `range`.
    private static func marks(in text: String, range: Range<String.Index>) -> [Range<String.Index>] {
        var marks: [Range<String.Index>] = []
        let utf8 = text.utf8
        var index = range.lowerBound
        while index < range.upperBound {
            guard utf8[index] == UInt8(ascii: "=") else {
                index = utf8.index(after: index)
                continue
            }
            let start = index
            while index < range.upperBound, utf8[index] == UInt8(ascii: "=") {
                index = utf8.index(after: index)
            }
            if utf8.distance(from: start, to: index) == 2 {
                marks.append(start..<index)
            }
        }
        return marks
    }

    // MARK: Reading view

    /// The runs with their highlights' marks taken out and the text between them highlighted. Only plain text holds a
    /// mark; code, links, tags and the like between two marks get highlighted too.
    static func apply(to runs: [InlineRun]) -> [InlineRun] {
        guard runs.contains(where: { $0.kind == .text && $0.text.contains("==") }) else { return runs }
        var flat = ""
        var starts: [String.Index] = []
        for run in runs {
            starts.append(flat.endIndex)
            flat += run.text
        }
        func run(holding range: Range<String.Index>) -> Int? {
            let index = (starts.lastIndex { $0 <= range.lowerBound }) ?? 0
            let end = index + 1 < starts.count ? starts[index + 1] : flat.endIndex
            return range.upperBound <= end ? index : nil
        }
        let pairs = pairs(in: flat, range: flat.startIndex..<flat.endIndex) { mark in
            run(holding: mark).map { runs[$0].kind == .text } ?? false
        }
        guard !pairs.isEmpty else { return runs }

        var result: [InlineRun] = []
        for (index, run) in runs.enumerated() {
            let start = starts[index]
            let end = index + 1 < starts.count ? starts[index + 1] : flat.endIndex
            // The run's text without the marks in it, cut where a highlight starts or ends.
            var cuts = [start, end]
            for pair in pairs {
                for bound in [pair.opening.lowerBound, pair.opening.upperBound, pair.closing.lowerBound, pair.closing.upperBound]
                    where bound > start && bound < end {
                    cuts.append(bound)
                }
            }
            cuts.sort()
            for (lower, upper) in zip(cuts, cuts.dropFirst()) where lower < upper {
                guard !pairs.contains(where: { $0.opening.contains(lower) || $0.closing.contains(lower) }) else { continue }
                var piece = run
                if piece.kind == .text || piece.kind == .lineBreak {
                    piece.text = String(flat[lower..<upper])
                }
                piece.highlight = pairs.first { $0.content.contains(lower) }?.color ?? run.highlight
                result.append(piece)
            }
        }
        return result
    }

    // MARK: Editor

    /// The highlights in a paragraph, heading or table cell of a parsed note. A mark can't sit in code, inline HTML, a
    /// link or an image inside it, or where `isExcluded` says, as in a comment or a formula. A backslash before a mark
    /// keeps it text.
    static func pairs(in container: Markup, range: Range<String.Index>, text: String, map: SourceMap,
                      isExcluded: (String.Index) -> Bool) -> [Pair] {
        guard text[range].contains("==") else { return [] }
        let opaque = opaqueRanges(in: container, map: map)
        return pairs(in: text, range: range) { mark in
            !isExcluded(mark.lowerBound) && !opaque.contains { $0.overlaps(mark) } && !InlineScanner.isEscaped(mark.lowerBound, in: text)
        }
    }

    /// The code, inline HTML, links and images inside a paragraph, heading or table cell, where Obsidian's own inline
    /// syntax doesn't apply.
    static func opaqueRanges(in container: Markup, map: SourceMap) -> [Range<String.Index>] {
        var opaque: [Range<String.Index>] = []
        func collect(_ markup: Markup) {
            switch markup {
            case is InlineCode, is InlineHTML, is Markdown.Link, is Markdown.Image:
                if let range = markup.range.flatMap(map.range(of:)) { opaque.append(range) }
            default:
                markup.children.forEach(collect)
            }
        }
        container.children.forEach(collect)
        return opaque
    }
}
