import Foundation
import Markdown

extension MarkdownFormatting {
    /// A styled span's delimiters, in the note's UTF-16 offsets.
    struct StyledSpan: Equatable {
        let open: NSRange
        let close: NSRange

        /// The delimiters and the text between them.
        var range: NSRange { NSRange(location: open.location, length: NSMaxRange(close) - open.location) }
        /// The text between the delimiters.
        var content: NSRange { NSRange(location: NSMaxRange(open), length: close.location - NSMaxRange(open)) }
    }

    /// The spans of `style` in the note. Bold, italic, strikethrough and code come from the Markdown parser, so a `*`
    /// that only looks like a delimiter, as in `2 * 3 * 4`, doesn't count. The parser doesn't know `==`, so highlights
    /// are paired on each of `lines`, and only where text touches the inside of both delimiters.
    static func spans(of style: InlineStyle, in text: String, lines: [NSRange]) -> [StyledSpan] {
        guard style != .highlight else {
            return lines.flatMap { highlights(on: $0, in: text as NSString) }
        }
        let note = ParsedNote(text)
        var spans: [StyledSpan] = []
        collect(style, in: note.document, note: note, into: &spans)
        return spans
    }

    private static func collect(_ style: InlineStyle, in markup: Markup, note: ParsedNote, into spans: inout [StyledSpan]) {
        if isStyled(markup, style), let range = markup.range.flatMap(note.map.range(of:)) {
            let nsRange = NSRange(range, in: note.text)
            let source = note.text[range]
            let width = switch style {
            case .bold, .highlight: 2
            case .italic: 1
            case .strikethrough: source.prefix { $0 == "~" }.count
            case .code: source.prefix { $0 == "`" }.count
            }
            // A code span closes with as many backticks as it opens with.
            if width > 0, nsRange.length >= width * 2, style != .code || source.suffix(width).allSatisfy({ $0 == "`" }) {
                spans.append(StyledSpan(
                    open: NSRange(location: nsRange.location, length: width),
                    close: NSRange(location: NSMaxRange(nsRange) - width, length: width)
                ))
            }
        }
        guard markup.childrenHaveSourceRanges else { return }
        for child in markup.children {
            collect(style, in: child, note: note, into: &spans)
        }
    }

    private static func isStyled(_ markup: Markup, _ style: InlineStyle) -> Bool {
        switch style {
        case .bold: markup is Strong
        case .italic: markup is Emphasis
        case .strikethrough: markup is Strikethrough
        case .code: markup is InlineCode
        case .highlight: false
        }
    }

    /// `==text==` pairs on a line, read from the left. An opener needs text right after it and a closer text right
    /// before it, so `x == y == z` has none.
    private static func highlights(on line: NSRange, in text: NSString) -> [StyledSpan] {
        var spans: [StyledSpan] = []
        var opener: NSRange?
        var location = line.location
        while location < NSMaxRange(line) {
            guard text.character(at: location) == 0x3D else {
                location += 1
                continue
            }
            var end = location
            while end < NSMaxRange(line), text.character(at: end) == 0x3D { end += 1 }
            if end - location >= 2 {
                let touchesAfter = end < NSMaxRange(line) && !isSpace(text.character(at: end))
                let touchesBefore = location > line.location && !isSpace(text.character(at: location - 1))
                if let open = opener, touchesBefore {
                    spans.append(StyledSpan(open: open, close: NSRange(location: location, length: 2)))
                    opener = nil
                } else if touchesAfter {
                    opener = NSRange(location: end - 2, length: 2)
                }
            }
            location = end
        }
        return spans
    }

    private static func isSpace(_ character: unichar) -> Bool {
        character == 0x20 || character == 0x09
    }

    /// The innermost span whose text holds all of `range`.
    static func span(around range: NSRange, in spans: [StyledSpan]) -> StyledSpan? {
        spans.filter { span in
            span.content.location <= range.location && NSMaxRange(range) <= NSMaxRange(span.content)
        }
        .min { $0.range.length < $1.range.length }
    }

    /// A wikilink, embed, tag or bare URL that holds `word`, which a style wraps whole: markers inside `[[Note]]`
    /// would point the link at a note that doesn't exist, and inside `#tag` would end the tag.
    static func inlineMatch(holding word: NSRange, in text: NSString) -> NSRange? {
        let line = EditingRules.contentRange(ofLineAt: word.location, in: text)
        let lineText = text.substring(with: line)
        return InlineScanner.matches(in: lineText)
            .map { NSRange($0.range, in: lineText) }
            .first { $0.location <= word.location - line.location && NSMaxRange(word) - line.location <= NSMaxRange($0) }
            .map { NSRange(location: $0.location + line.location, length: $0.length) }
    }
}
