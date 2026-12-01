import Foundation
import Markdown

public struct SyntaxSpan: Equatable, Sendable {
    public enum Role: Equatable, Sendable {
        case frontmatter
        case heading(level: Int)
        case strong
        case emphasis
        case strikethrough
        /// Inline code and code blocks.
        case code
        /// Markdown links, wikilinks and bare URLs.
        case link
        case tag
        case quote
        /// Syntax characters shown dimmed: `#`, `**`, `[[`, `]]`, `%%`.
        case marker
        /// A `%%comment%%`, marks included, shown dimmed and with no Markdown inside.
        case comment
        /// The text between the marks of a `==highlight==`.
        case highlight(HighlightColor)
        /// A footnote reference, `[^1]`, or the label that opens a footnote's definition.
        case footnote
    }

    public let range: NSRange
    public let role: Role
}

/// Styles for the source editor, in the order to apply them, so markers end up on top.
public enum SyntaxHighlighter {
    public static func spans(in text: String) -> [SyntaxSpan] {
        let note = ParsedNote(text, readsMath: true)
        let comments = note.comments()
        let footnotes = Set(Footnotes.DefinitionLabels(in: note, comments: comments).keys(in: [note.document]))
        return spans(in: note, inline: InlineScanner.matches(in: text), comments: comments, footnotes: footnotes)
    }

    static func spans(in note: ParsedNote, inline: [InlineMatch], comments: [Range<String.Index>], footnotes: Set<String>) -> [SyntaxSpan] {
        var collector = SpanCollector(text: note.text, map: note.map, comments: comments, math: note.math, footnotes: footnotes)
        if let frontmatter = note.frontmatter {
            collector.addFrontmatter(frontmatter)
        }
        collector.visit(note.document)
        collector.addObsidianSyntax(inline, comments: comments)
        return collector.spans + collector.markers
    }
}

/// A note parsed once, so the highlighter and the live preview share the work on every keystroke.
struct ParsedNote {
    let text: String
    let map: SourceMap
    let frontmatter: Frontmatter?
    let document: Document
    /// The formulas, for a note parsed with `readsMath`. The parse saw them blanked out (see `MathScanner`).
    let math: [MathSpan]
    /// False when the formulas and the parse kept changing each other and the scan gave up.
    let mathSettled: Bool

    /// `detectsFrontmatter` is false for a piece of a note that doesn't start at its top.
    init(_ text: String, detectsFrontmatter: Bool = true, readsMath: Bool = false) {
        self.text = text
        map = SourceMap(text: text)
        let frontmatter = detectsFrontmatter ? Frontmatter.find(in: text) : nil
        self.frontmatter = frontmatter
        // The body starts at the same UTF-8 offset in the text with its formulas blanked out.
        let bodyOffset = frontmatter.map { text.utf8.distance(from: text.startIndex, to: $0.blockRange.upperBound) } ?? 0
        func parse(_ source: String) -> Document {
            var text = source
            if let frontmatter {
                // Frontmatter lines become empty lines, so the parser's line numbers match the original text.
                let body = source.utf8.index(source.startIndex, offsetBy: bodyOffset)
                text = String(repeating: "\n", count: frontmatter.lineCount) + source[body...]
            }
            // Footnote definitions stay paragraphs, so `[^1]: https://…` can't define a link (see `Footnotes`).
            return SetextHeadings.parse(text, keepsLength: true) { Document(parsing: Footnotes.neutralizingDefinitions(in: $0)) }.document
        }
        var document = parse(text)
        let bodyStart = frontmatter?.blockRange.upperBound ?? text.startIndex
        (math, mathSettled) = readsMath ? MathScanner.spans(in: text, from: bodyStart, document: &document, map: map, parse: parse) : ([], true)
        self.document = document
    }
}

struct SpanCollector {
    let text: String
    let map: SourceMap
    var spans: [SyntaxSpan] = []
    var markers: [SyntaxSpan] = []
    /// Code, comments and frontmatter, where wikilinks and tags don't apply.
    var excluded: [Range<String.Index>] = []
    /// Markdown links and images, whose destinations and labels hold no bare URL of their own.
    var linkRanges: [Range<String.Index>] = []
    /// Tables, where a `|` ends a bare URL along with its cell.
    var tables: [Range<String.Index>] = []
    /// Markdown inside a comment is just text.
    let comments: CommentRanges<String.Index>
    /// So is Markdown inside a formula.
    let formulas: CommentRanges<String.Index>
    /// The footnote labels the note defines, by `Footnotes.key(of:)`. A reference to another one stays text.
    let footnotes: Set<String>

    init(text: String, map: SourceMap, comments: [Range<String.Index>], math: [MathSpan] = [], footnotes: Set<String>) {
        self.text = text
        self.map = map
        self.footnotes = footnotes
        self.comments = CommentRanges(ranges: comments)
        formulas = CommentRanges(ranges: math.map(\.range))
        excluded = comments + math.map(\.range)
    }

    mutating func visit(_ markup: Markup) {
        if let range = markup.range.flatMap(map.range(of:)) {
            guard !comments.contains(range), !formulas.contains(range) else { return }
            let before = (spans: spans.count, markers: markers.count)
            style(markup, in: range)
            // A block can start inside a comment and run past it, as when the line after the comment carries on
            // its list item or quote. Its style starts in the comment, so it goes. The same goes for a formula.
            if !comments.ranges.isEmpty || !formulas.ranges.isEmpty {
                let startsInComment = { (span: SyntaxSpan) in
                    let location = text.utf16.index(text.startIndex, offsetBy: span.range.location)
                    return comments.holds(location) || formulas.holds(location)
                }
                spans.removeAll(from: before.spans, where: startsInComment)
                markers.removeAll(from: before.markers, where: startsInComment)
            }
        }
        guard markup.childrenHaveSourceRanges else { return }
        for child in markup.children {
            visit(child)
        }
    }

    private mutating func style(_ markup: Markup, in range: Range<String.Index>) {
        switch markup {
        case let heading as Heading:
            addHighlightsAndFootnotes(in: markup, range: range)
            if text[range].hasPrefix("#") {
                add(range, .heading(level: heading.level))
                addMarker(prefixOf: range, length: heading.level)
            } else if let underline = Analyzer.setextUnderline(of: NSRange(range, in: text), in: text as NSString),
                      let lineRange = Range(underline, in: text) {
                // Up to the underline, which cmark's range can run past.
                add(range.lowerBound..<lineRange.upperBound, .heading(level: heading.level))
                let content = text[lineRange].prefix { !$0.isNewline }
                addMarker(content.startIndex..<content.endIndex)
            } else {
                add(range, .heading(level: heading.level))
            }
        case is Strong:
            add(range, .strong)
            addDelimiters(of: range, length: 2)
        case is Emphasis:
            add(range, .emphasis)
            addDelimiters(of: range, length: 1)
        case is Strikethrough:
            add(range, .strikethrough)
            addDelimiters(of: range, length: text[range].prefix { $0 == "~" }.count)
        case is InlineCode, is CodeBlock, is HTMLBlock, is InlineHTML:
            if !(markup is HTMLBlock || markup is InlineHTML) {
                add(range, .code)
            }
            excluded.append(range)
        case is Markdown.Link:
            add(range, .link)
            linkRanges.append(range)
        case is Markdown.Image:
            linkRanges.append(range)
        case is BlockQuote:
            add(range, .quote)
        case is ThematicBreak:
            addMarker(range)
        case is Paragraph:
            addHighlightsAndFootnotes(in: markup, range: range)
            addBlockIDMarker(onLineEndingAt: range.upperBound, alone: false)
        case is Markdown.Table.Cell:
            addHighlightsAndFootnotes(in: markup, range: range)
        case is Markdown.Table:
            tables.append(range)
            addBlockIDMarker(onLineEndingAt: range.upperBound, alone: true)
        default:
            break
        }
    }

    /// Highlights and footnote labels, which CommonMark doesn't know.
    private mutating func addHighlightsAndFootnotes(in container: Markup, range: Range<String.Index>) {
        let isExcluded = { [comments, formulas] (index: String.Index) in comments.holds(index) || formulas.holds(index) }
        for pair in Highlights.pairs(in: container, range: range, text: text, map: map, isExcluded: isExcluded) {
            add(pair.content, .highlight(pair.color))
            addMarker(pair.opening)
            addMarker(pair.closing)
        }
        for label in Footnotes.labels(in: container, range: range, text: text, map: map, defined: footnotes, isExcluded: isExcluded) {
            add(label.range, .footnote)
        }
    }

    /// Dims the `^id` that ends a paragraph, which reading view hides. Right under a table, with no blank line
    /// between them, the line that holds only `^id` is the table's last row.
    private mutating func addBlockIDMarker(onLineEndingAt end: String.Index, alone: Bool) {
        let lineStart = map.lineStart(of: end)
        let line = text[lineStart..<end]
        guard line.contains("^"), let match = line.firstMatch(of: BodyScan.blockIDPattern),
              !alone || line[..<match.range.lowerBound].allSatisfy({ $0 == " " || $0 == "\t" }) else { return }
        addMarker(text.index(before: match.output.id.startIndex)..<match.output.id.endIndex)
    }

    mutating func addFrontmatter(_ frontmatter: Frontmatter) {
        add(frontmatter.blockRange, .frontmatter)
        excluded.append(frontmatter.blockRange)
    }

    /// Wikilinks, tags and bare URLs, from `InlineScanner.matches(in: text)`, and `comments`, all in the order
    /// they come.
    mutating func addObsidianSyntax(_ matches: [InlineMatch], comments: [Range<String.Index>]) {
        var nextComment = comments.startIndex
        func addComments(before location: String.Index) {
            while nextComment < comments.endIndex, comments[nextComment].lowerBound < location {
                addComment(comments[nextComment])
                nextComment += 1
            }
        }
        for match in matches {
            addComments(before: match.range.lowerBound)
            if case .url = match.kind {
                let blocked = excluded.filter { $0.overlaps(match.range) } + linkRanges.filter { $0.overlaps(match.range) }
                let inTableRow = tables.contains { $0.contains(match.range.lowerBound) }
                if let linked = BareURL.linkedRange(of: match, in: text, blocked: blocked, inTableRow: inTableRow) {
                    add(linked, .link)
                }
                continue
            }
            guard !excluded.contains(where: { $0.overlaps(match.range) }) else { continue }
            switch match.kind {
            case .wikiLink(let link):
                add(match.range, .link)
                addMarker(prefixOf: match.range, length: link.isEmbed ? 3 : 2)
                addMarker(suffixOf: match.range, length: 2)
            case .tag:
                add(match.range, .tag)
            case .url:
                break
            }
        }
        addComments(before: text.endIndex)
    }

    /// The comment dimmed, and its `%%` marks more so. One that nothing closes has no closing mark.
    private mutating func addComment(_ range: Range<String.Index>) {
        add(range, .comment)
        addMarker(prefixOf: range, length: 2)
        let comment = text.unicodeScalars[range]
        if comment.count >= 4, comment.suffix(2).allSatisfy({ $0 == "%" }) {
            addMarker(suffixOf: range, length: 2)
        }
    }

    mutating func add(_ range: Range<String.Index>, _ role: SyntaxSpan.Role) {
        spans.append(SyntaxSpan(range: NSRange(range, in: text), role: role))
    }

    private mutating func addMarker(_ range: Range<String.Index>) {
        markers.append(SyntaxSpan(range: NSRange(range, in: text), role: .marker))
    }

    private mutating func addMarker(prefixOf range: Range<String.Index>, length: Int) {
        let end = text.index(range.lowerBound, offsetBy: length, limitedBy: range.upperBound) ?? range.upperBound
        addMarker(range.lowerBound..<end)
    }

    private mutating func addMarker(suffixOf range: Range<String.Index>, length: Int) {
        let start = text.index(range.upperBound, offsetBy: -length, limitedBy: range.lowerBound) ?? range.lowerBound
        addMarker(start..<range.upperBound)
    }

    private mutating func addDelimiters(of range: Range<String.Index>, length: Int) {
        guard length > 0 else { return }
        addMarker(prefixOf: range, length: length)
        addMarker(suffixOf: range, length: length)
    }
}

extension Markup {
    /// False for the paragraph cmark-gfm splits off the lines above a table header. It has no source range, and
    /// the ranges inside it count from the top of the note, so they point at the wrong text.
    var childrenHaveSourceRanges: Bool {
        !(self is Paragraph && range == nil)
    }
}

/// swift-markdown reports columns in UTF-8 bytes, but NSTextView works in UTF-16 offsets.
struct SourceMap {
    let text: String
    private let lineStarts: [String.Index]

    init(text: String) {
        self.text = text
        var starts = [text.startIndex]
        for index in text.indices where text[index].isLineBreak {
            starts.append(text.index(after: index))
        }
        lineStarts = starts
    }

    func range(of source: SourceRange) -> Range<String.Index>? {
        guard let lower = index(of: source.lowerBound),
              let upper = index(of: source.upperBound),
              lower <= upper else { return nil }
        return lower..<upper
    }

    var lineCount: Int {
        lineStarts.count
    }

    /// Where the line holding `index` starts.
    func lineStart(of index: String.Index) -> String.Index {
        lineStarts[line(of: index)]
    }

    /// The zero-based line that `index` is on.
    func line(of index: String.Index) -> Int {
        // Binary search for the last line that starts at or before `index`.
        var low = 0
        var high = lineStarts.count - 1
        while low < high {
            let middle = (low + high + 1) / 2
            if lineStarts[middle] <= index {
                low = middle
            } else {
                high = middle - 1
            }
        }
        return low
    }

    /// The text of a zero-based line, without its line break.
    func contentRange(ofLine line: Int) -> Range<String.Index> {
        let start = lineStarts[line]
        let end = line + 1 < lineStarts.count ? text.index(before: lineStarts[line + 1]) : text.endIndex
        return start..<end
    }

    private func index(of location: SourceLocation) -> String.Index? {
        // Inside a paragraph cmark-gfm splits off above a table, a column can be 0.
        guard location.line >= 1, location.line <= lineStarts.count, location.column >= 1 else { return nil }
        return text.utf8.index(lineStarts[location.line - 1], offsetBy: location.column - 1, limitedBy: text.endIndex)
    }
}
