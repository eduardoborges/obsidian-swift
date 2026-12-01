import Foundation
import Markdown

/// Obsidian reads a setext underline only right under a paragraph's first line, so a setext title is always one line.
/// Under a longer paragraph, `---` is a rule and `===` is text, where CommonMark makes the whole paragraph a heading.
/// A footnote definition's line isn't a title either: the `---` under it is a rule.
enum SetextHeadings {
    /// `text` parsed by `parse`, and parsed again with each underline that cmark read where Obsidian wouldn't changed,
    /// until none is left, with the text the last parse read. Three dashes or more become `***`, a rule that can't
    /// underline anything. Fewer dashes, and `=`, get a backslash: in place of their first mark when `keepsLength`,
    /// for the editor, whose ranges have to stay put, or before it for reading view, which shows it.
    static func parse(_ text: String, keepsLength: Bool, parse: (String) -> Document) -> (document: Document, text: String) {
        var text = text
        var document = parse(text)
        // An underline that stops being one can make the line under it one, as in `a\nb\n===\n---`. Each pass
        // changes at least one underline for good, so this ends.
        while let reread = rereading(text, document: document, keepsLength: keepsLength) {
            text = reread
            document = parse(text)
        }
        return (document, text)
    }

    /// `text`, which `document` was parsed from, with the underlines cmark read where Obsidian wouldn't changed, or
    /// `nil` when there's none.
    private static func rereading(_ text: String, document: Document, keepsLength: Bool) -> String? {
        let headings = setextHeadings(in: document)
        guard !headings.isEmpty else { return nil }
        let map = SourceMap(text: text)
        var underlines: [Range<String.Index>] = []
        for heading in headings {
            guard let range = heading.range else { continue }
            let first = range.lowerBound.line - 1
            let last = min(range.upperBound.line - 1, map.lineCount - 1)
            let isDefinition = Footnotes.definitionOpening(in: text[map.contentRange(ofLine: first)]) != nil
            guard isDefinition || spansLines(heading), first < last else { continue }
            let underline = (first + 1...last).lazy.compactMap { underlineMarks(in: text[map.contentRange(ofLine: $0)]) }.first
            if let underline {
                underlines.append(underline)
            }
        }
        guard !underlines.isEmpty else { return nil }

        var result = ""
        var cursor = text.startIndex
        for marks in underlines.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            result += text[cursor..<marks.lowerBound]
            let count = text[marks].count
            if text[marks.lowerBound] == "-", count >= 3 {
                result += String(repeating: "*", count: count)
            } else {
                result += "\\" + text[(keepsLength ? text.index(after: marks.lowerBound) : marks.lowerBound)..<marks.upperBound]
            }
            cursor = marks.upperBound
        }
        return result + text[cursor...]
    }

    /// The headings cmark read from an underline, at any depth: the ones that run over more than one line.
    private static func setextHeadings(in markup: Markup) -> [Heading] {
        switch markup {
        case let heading as Heading:
            guard let range = heading.range, range.lowerBound.line < range.upperBound.line else { return [] }
            return [heading]
        case is Document, is BlockQuote, is ListItemContainer, is ListItem:
            return markup.children.flatMap(setextHeadings(in:))
        default:
            return []
        }
    }

    /// Whether a heading's title holds a line break.
    private static func spansLines(_ markup: Markup) -> Bool {
        markup.children.contains { $0 is SoftBreak || $0 is LineBreak || spansLines($0) }
    }

    /// The run of `=` or `-` on a line that holds only an underline, after any indentation and quote marks.
    private static func underlineMarks(in line: Substring) -> Range<String.Index>? {
        line.wholeMatch(of: /[ \t>]*(?<marks>=+|-+)[ \t]*/).map { $0.output.marks.startIndex..<$0.output.marks.endIndex }
    }
}
