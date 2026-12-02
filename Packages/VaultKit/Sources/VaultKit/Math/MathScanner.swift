import Foundation
import Markdown

/// A TeX formula in a note, which reading view and the editor draw with MathJax, as Obsidian does.
public struct MathSpan: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// `$…$` in a line of text.
        case inline
        /// `$$…$$` inside a paragraph. It shows displayed: centered, on a line of its own.
        case display
        /// A line that starts with `$$`, then lines of TeX up to a line that ends with `$$`.
        case block
    }

    /// The whole formula, dollar signs included.
    public let range: Range<String.Index>
    /// The TeX between the dollar signs, without the quote marks and indentation of the lines it runs over.
    public let source: String
    public let kind: Kind
    /// False for a block that nothing closes, which runs to the end of its quote, callout or list item, or of the note.
    var isClosed = true

    public var isDisplay: Bool { kind != .inline }
}

/// Finds formulas the way Obsidian's reading view does, before CommonMark sees the text, since cmark would read
/// the `_`, `*` and backslashes inside them as Markdown.
///
/// Inline: a `$` that isn't followed by a space or a tab opens a formula, which the next `$` closes that doesn't
/// follow a space or a tab and isn't followed by a digit. So `$5 and $10` stays text, while `$100K … R$ 25` is a
/// formula, as in Obsidian. `$$…$$` is displayed. A backslash keeps the next character from opening or closing
/// one, and a formula stays inside its paragraph, heading or table cell. Block: a line that starts with `$$`
/// and has no other `$` opens one, which runs to the first line that ends with as many `$` and has no `$`
/// before them, or to the end of the note. A `$` in code, HTML, a comment or a link's address is text.
enum MathScanner {
    /// The formulas in `text` from `start`, which has to be where a line starts, in the order they come.
    /// `document` is `text` parsed as it is, and it comes back as `parse` reads `text` with the formulas masked.
    /// `settled` is false when the rounds below never agreed, so the formulas may hang on text far from them.
    static func spans(in text: String, from start: String.Index, document: inout Document, map: SourceMap,
                      parse: (String) -> Document) -> (spans: [MathSpan], settled: Bool) {
        guard text.utf8[start...].contains(UInt8(ascii: "$")) else { return ([], true) }
        // Obsidian reads a `$$` block before fences, comments and HTML, and a formula before a `%%` that starts in
        // it. cmark doesn't, so a fence inside a block runs to the end of the note, past later formulas. Each round
        // reads the parse of the text with the last round's formulas masked, until two rounds agree. The second
        // round usually does, and its parse is the one the note needs anyway.
        var spans: [MathSpan] = []
        for _ in 0..<4 {
            var found = find(in: text, from: start, document: document, map: map, formulas: spans)
            // A formula inside one the last round found and this one doesn't was read from a parse that had that
            // text masked, without its bold or strikethrough. It waits for the next round's parse, which shows it.
            let gone = spans.filter { !found.contains($0) }
            found.removeAll { span in gone.contains { $0.range.overlaps(span.range) } }
            guard found != spans else { return (spans, true) }
            spans = found
            document = parse(spans.isEmpty ? text : masking(spans, in: text))
        }
        return (spans, false)
    }

    /// The formulas in `text`, with `document` its parse and `formulas` what that parse has masked.
    private static func find(in text: String, from start: String.Index, document: Document, map: SourceMap,
                             formulas: [MathSpan]) -> [MathSpan] {
        var comments: [Range<String.Index>] = []
        if text.utf8[start...].contains(UInt8(ascii: "%")) {
            let literal = (Comments.codeRanges(in: document, map: map) + formulas.map(\.range)).sorted { $0.lowerBound < $1.lowerBound }
            comments = Comments.ranges(in: text, from: start, code: literal, listItems: Comments.listItemRanges(in: document, map: map))
        }
        // Obsidian finds blocks before what's inside paragraphs, so only code and HTML blocks and comments keep a
        // line from opening one.
        let skipped = (literalBlocks(in: document, map: map) + comments).sorted { $0.lowerBound < $1.lowerBound }

        let blocks = blockSpans(in: text, from: start, skipping: skipped, document: document, map: map)
        var spans = blocks
        for container in inlineContainers(in: document, map: map) {
            let comments = comments.filter { $0.overlaps(container.range) }
            let column = column(of: container.range.lowerBound, in: text.unicodeScalars)
            for segment in subtracting(blocks.map(\.range), from: container.range) {
                spans += inlineSpans(in: text, segment, comments: comments, constructs: container.constructs, paragraphColumn: column)
            }
        }
        // Never two over the same text, which masking relies on.
        var kept: [MathSpan] = []
        for span in spans.sorted(by: { $0.range.lowerBound < $1.range.lowerBound }) where kept.last.map({ $0.range.upperBound <= span.range.lowerBound }) ?? true {
            kept.append(span)
        }
        return kept
    }

    /// `text` with each formula's characters swapped for `x`s of the same UTF-8 length, so cmark parses what's
    /// around them as Obsidian does, and the source map still points at the right characters. Line breaks
    /// stay, and so do the indentation and quote marks that start each line a formula runs over.
    static func masking(_ spans: [MathSpan], in text: String) -> String {
        rewriting(spans, in: text) { span, piece, output in
            for scalar in piece {
                output.append(contentsOf: repeatElement("x", count: UTF8.width(scalar)))
            }
        }
    }

    /// Rebuilds `text` with `replace` writing each formula's characters (see `replacement(for:in:replace:)`).
    static func rewriting(_ spans: [MathSpan], in text: String, replace: Replacer) -> String {
        let scalars = text.unicodeScalars
        var output = String.UnicodeScalarView()
        var cursor = scalars.startIndex
        for span in spans {
            output.append(contentsOf: scalars[cursor..<span.range.lowerBound])
            output.append(contentsOf: replacement(for: span, in: scalars, replace: replace))
            cursor = span.range.upperBound
        }
        output.append(contentsOf: scalars[cursor...])
        return String(output)
    }

    /// Writes a line of a formula's characters in its place.
    typealias Replacer = (_ span: MathSpan, _ line: Substring.UnicodeScalarView, _ output: inout String.UnicodeScalarView) -> Void

    /// What takes a formula's place: `replace` writes its characters a line at a time. Between lines, the line
    /// break stays, and so do the next line's indentation and its quote marks, as deep as the formula's first line,
    /// so the formula stays in its quote, callout or list item.
    static func replacement(for span: MathSpan, in scalars: String.UnicodeScalarView, replace: Replacer) -> String.UnicodeScalarView {
        var output = String.UnicodeScalarView()
        let depth = quoteDepth(before: span.range.lowerBound, in: scalars)
        var lineStart = span.range.lowerBound
        while lineStart < span.range.upperBound {
            var lineEnd = lineStart
            while lineEnd < span.range.upperBound, !isLineBreak(scalars[lineEnd]) {
                lineEnd = scalars.index(after: lineEnd)
            }
            replace(span, scalars[lineStart..<lineEnd], &output)
            guard lineEnd < span.range.upperBound else { break }
            let next = lineBreakEnd(at: lineEnd, in: scalars, limit: span.range.upperBound)
            output.append(contentsOf: scalars[lineEnd..<next])
            let prefixEnd = prefixEnd(from: next, depth: depth, in: scalars, limit: span.range.upperBound)
            output.append(contentsOf: scalars[next..<prefixEnd])
            lineStart = prefixEnd
        }
        return output
    }

    // MARK: Blocks

    /// What the parse says about where a `$$` block can open and how far it can run.
    private struct BlockContext {
        /// The first and last line of each quote, callout and list item, from zero.
        private var containers: [ClosedRange<Int>] = []
        /// For each line that carries on a paragraph, the column the paragraph's text starts at on its first line.
        private var paragraphColumns: [Int: Int] = [:]
        private let lastLine: Int

        init(document: Document, map: SourceMap) {
            lastLine = map.lineCount - 1
            let scalars = map.text.unicodeScalars
            func visit(_ markup: Markup) {
                guard let range = markup.range, markup.childrenHaveSourceRanges else { return }
                let lines = (range.lowerBound.line - 1)...(range.upperBound.line - 1)
                switch markup {
                case is BlockQuote, is ListItem:
                    containers.append(lines)
                case is Paragraph where lines.count > 1:
                    let start = contentStart(ofLineAt: map.contentRange(ofLine: lines.lowerBound).lowerBound, in: scalars)
                    let column = MathScanner.column(of: start, in: scalars)
                    for line in lines.dropFirst() {
                        paragraphColumns[line] = column
                    }
                default:
                    break
                }
                if markup is BlockContainer || markup is ListItemContainer {
                    markup.children.forEach(visit)
                }
            }
            visit(document)
        }

        /// The last line a block that opens on `line` can reach: the end of the quote, callout or list item it's in,
        /// as Obsidian reads a block inside one from that container's text alone.
        func lastLine(forBlockOn line: Int) -> Int {
            containers.filter { $0.contains(line) }.map(\.upperBound).min() ?? lastLine
        }

        /// Whether `$$` at `column` on `line` is text of the paragraph that line carries on: it's indented four
        /// columns or more past that paragraph's text, as for indented code.
        func continuesParagraph(_ line: Int, at column: Int) -> Bool {
            paragraphColumns[line].map { column - $0 >= 4 } ?? false
        }
    }

    private static func blockSpans(in text: String, from start: String.Index, skipping skipped: [Range<String.Index>],
                                   document: Document, map: SourceMap) -> [MathSpan] {
        let scalars = text.unicodeScalars
        lazy var context = BlockContext(document: document, map: map)
        var spans: [MathSpan] = []
        var lineStart = start
        while lineStart < scalars.endIndex {
            let lineEnd = contentEnd(ofLineAt: lineStart, in: scalars)
            let open = contentStart(ofLineAt: lineStart, in: scalars)
            var dollarsEnd = open
            while dollarsEnd < lineEnd, scalars[dollarsEnd] == "$" {
                dollarsEnd = scalars.index(after: dollarsEnd)
            }
            let dollars = scalars.distance(from: open, to: dollarsEnd)
            // The opening line holds no other `$`, and another line of its container has to follow it.
            if dollars >= 2, !scalars[dollarsEnd..<lineEnd].contains("$"), !skipped.contains(where: { $0.contains(open) }) {
                let line = map.line(of: lineStart)
                let lastLine = context.lastLine(forBlockOn: line)
                if line < lastLine, !context.continuesParagraph(line, at: column(of: open, in: scalars)) {
                    let limit = map.contentRange(ofLine: lastLine).upperBound
                    let span = block(openingAt: open, dollars: dollars, firstLineEnd: lineEnd, limit: limit, in: scalars, text: text)
                    spans.append(span)
                    guard span.range.upperBound < scalars.endIndex else { break }
                    lineStart = lineBreakEnd(at: span.range.upperBound, in: scalars, limit: scalars.endIndex)
                    continue
                }
            }
            guard lineEnd < scalars.endIndex else { break }
            lineStart = lineBreakEnd(at: lineEnd, in: scalars, limit: scalars.endIndex)
        }
        return spans
    }

    /// A block that runs from `open` to the first line that closes it. Without one, it runs to the last line with
    /// text before `limit`, the end of its container's last line.
    private static func block(openingAt open: String.Index, dollars: Int, firstLineEnd: String.Index, limit: String.Index,
                              in scalars: String.UnicodeScalarView, text: String) -> MathSpan {
        let depth = quoteDepth(before: open, in: scalars)
        var lines: [Substring] = []
        let first = text[scalars.index(open, offsetBy: dollars)..<firstLineEnd].drop { $0 == " " }
        if !first.isEmpty { lines.append(first) }
        var linesWithText = lines.count

        var lineStart = lineBreakEnd(at: firstLineEnd, in: scalars, limit: scalars.endIndex)
        var end = firstLineEnd
        var isClosed = false
        while lineStart <= limit, lineStart < scalars.endIndex {
            let lineEnd = contentEnd(ofLineAt: lineStart, in: scalars)
            let content = prefixEnd(from: lineStart, depth: depth, in: scalars, limit: lineEnd)
            var trimmed = lineEnd
            while trimmed > content, scalars[scalars.index(before: trimmed)] == " " {
                trimmed = scalars.index(before: trimmed)
            }
            var run = trimmed
            while run > content, scalars[scalars.index(before: run)] == "$" {
                run = scalars.index(before: run)
            }
            let isClosing = scalars.distance(from: run, to: trimmed) >= dollars && !scalars[content..<run].contains("$")
            if isClosing {
                let before = text[content..<run].trimmingSuffix(while: { $0 == " " })
                if !before.isEmpty { lines.append(Substring(before)) }
                end = lineEnd
                isClosed = true
                break
            }
            lines.append(text[content..<lineEnd])
            if scalars[content..<lineEnd].contains(where: { $0 != " " && $0 != "\t" }) {
                linesWithText = lines.count
                end = lineEnd
            }
            guard lineEnd < limit else { break }
            lineStart = lineBreakEnd(at: lineEnd, in: scalars, limit: scalars.endIndex)
        }
        if !isClosed {
            lines.removeLast(lines.count - linesWithText)
        }
        return MathSpan(range: open..<end, source: lines.joined(separator: "\n"), kind: .block, isClosed: isClosed)
    }

    // MARK: Inline

    /// Something in a paragraph, heading or cell that Obsidian reads before a formula that opens inside it, since it
    /// starts first.
    private struct Construct {
        let range: Range<String.Index>
        /// Where a formula can be inside it: the text of emphasis, a strikethrough, a highlight or a link's label.
        /// Nil for code, HTML, an image or an autolink, where a `$` is text.
        let content: Range<String.Index>?
    }

    /// Paragraphs, headings and table cells, each with the constructs in it by where they start.
    private static func inlineContainers(in document: Document, map: SourceMap) -> [(range: Range<String.Index>, constructs: [String.Index: Construct])] {
        var containers: [(range: Range<String.Index>, constructs: [String.Index: Construct])] = []
        func visit(_ markup: Markup) {
            switch markup {
            case is Paragraph, is Heading, is Markdown.Table.Cell:
                guard markup.childrenHaveSourceRanges else { return }
                let positions = InlinePositions(of: markup, map: map)
                // cmark ends a setext heading on the line after its underline, over the next block, so that one goes
                // from the first character of its text to the last. A text node can end where it starts, after a
                // `~~` that closes nothing, so the rest go by their own range.
                let isSetextHeading = markup is Heading && markup.range.map { $0.lowerBound.line < $0.upperBound.line } ?? false
                guard let range = isSetextHeading ? positions.extent(of: markup.children) : markup.range.flatMap(map.range(of:)) else { return }
                var constructs: [String.Index: Construct] = [:]
                collectConstructs(in: markup, positions: positions, into: &constructs)
                containers.append((range, constructs))
            case is CodeBlock, is HTMLBlock:
                return
            case let table as Markdown.Table where !table.headHasSourceRanges:
                visit(table.body)
            default:
                guard markup.childrenHaveSourceRanges else { return }
                markup.children.forEach(visit)
            }
        }
        visit(document)
        return containers
    }

    private static func collectConstructs(in markup: Markup, positions: InlinePositions, into constructs: inout [String.Index: Construct]) {
        let scalars = positions.map.text.unicodeScalars
        for child in markup.children {
            guard var range = positions.range(of: child) else { continue }
            if child is Strikethrough {
                // Obsidian strikes through only with `~~`, while cmark-gfm takes a single `~` too.
                guard scalars[range.lowerBound...].prefix(2).allSatisfy({ $0 == "~" }) else {
                    collectConstructs(in: child, positions: positions, into: &constructs)
                    continue
                }
                // cmark-gfm ends one that spans lines on its first line, so it ends at its `~~` after the text.
                if let content = positions.extent(of: child.children),
                   let end = scalars.index(content.upperBound, offsetBy: 2, limitedBy: scalars.endIndex) {
                    range = range.lowerBound..<max(range.upperBound, end)
                }
            }
            // An empty range marks nothing, and the scan would stand still on it.
            guard !range.isEmpty else { continue }
            let construct: Construct
            switch child {
            case is InlineCode, is InlineHTML, is Markdown.Image:
                construct = Construct(range: range, content: nil)
            // An autolink is all address.
            case is Markdown.Link where positions.map.text.unicodeScalars[range.lowerBound] != "[":
                construct = Construct(range: range, content: nil)
            case is Markdown.Link, is Strong, is Emphasis, is Strikethrough:
                // Nothing inside, as in `[](url)`.
                guard let content = positions.extent(of: child.children) else {
                    construct = Construct(range: range, content: nil)
                    break
                }
                // cmark-gfm gives `***a***` emphasis and strong with the same range, and the inner one has the text.
                guard content.lowerBound > range.lowerBound else {
                    collectConstructs(in: child, positions: positions, into: &constructs)
                    continue
                }
                construct = Construct(range: range, content: content)
            default:
                collectConstructs(in: child, positions: positions, into: &constructs)
                continue
            }
            constructs[range.lowerBound] = construct
            if construct.content != nil {
                collectConstructs(in: child, positions: positions, into: &constructs)
            }
        }
    }

    /// Where the inline nodes of a paragraph, heading or cell are. cmark-gfm counts the columns on a paragraph's
    /// later lines from where it took that line's text to start: as far in as the first line's text on a lazy line
    /// of a list item or quote, or after a task's checkbox, and from the start of a line it took the indentation
    /// off. The node after each line break starts where that line's text does, past its indentation and quote
    /// marks, which gives each line's shift.
    struct InlinePositions {
        let map: SourceMap
        /// The container's first line, from one, and the bytes to take off the columns cmark reports on it and each
        /// line after it. A line no node starts on, inside a code span over several lines, shifts as the one above.
        private var firstLine = 1
        private var shifts: [Int] = []

        init(of container: Markup, map: SourceMap) {
            self.map = map
            guard let range = container.range, range.lowerBound.line <= range.upperBound.line else { return }
            firstLine = range.lowerBound.line
            let scalars = map.text.unicodeScalars
            var found = [Int?](repeating: nil, count: range.upperBound.line - firstLine + 1)
            func visit(_ markup: Markup) {
                var afterBreak = false
                for child in markup.children {
                    if afterBreak, let location = child.range?.lowerBound, found.indices.contains(location.line - firstLine),
                       location.line <= map.lineCount {
                        let line = map.contentRange(ofLine: location.line - 1)
                        let text = scalars[line].firstIndex { $0 != " " && $0 != "\t" && $0 != ">" } ?? line.upperBound
                        found[location.line - firstLine] = location.column - 1 - map.text.utf8.distance(from: line.lowerBound, to: text)
                    }
                    afterBreak = child is SoftBreak || child is LineBreak
                    visit(child)
                }
            }
            visit(container)
            var shift = 0
            shifts = found.map { value in
                shift = value ?? shift
                return shift
            }
        }

        func range(of markup: Markup) -> Range<String.Index>? {
            guard let range = markup.range, let lower = index(of: range.lowerBound), let upper = index(of: range.upperBound),
                  lower <= upper else { return nil }
            return lower..<upper
        }

        /// From where the first of `nodes` starts to where the last one to end does.
        func extent(of nodes: some Sequence<Markup>) -> Range<String.Index>? {
            let ranges = nodes.compactMap(range(of:))
            guard let first = ranges.first, let last = ranges.map(\.upperBound).max() else { return nil }
            return first.lowerBound..<max(first.lowerBound, last)
        }

        /// Within the line, since an inline node never reaches past the end of one.
        private func index(of location: SourceLocation) -> String.Index? {
            guard location.line >= 1, location.line <= map.lineCount, location.column >= 1 else { return nil }
            let shift = shifts.indices.contains(location.line - firstLine) ? shifts[location.line - firstLine] : 0
            let line = map.contentRange(ofLine: location.line - 1)
            let offset = max(location.column - 1 - shift, 0)
            return map.text.utf8.index(line.lowerBound, offsetBy: offset, limitedBy: line.upperBound) ?? line.upperBound
        }
    }

    /// The formulas in `bounds`, read from left to right as Obsidian does: a construct that starts before a `$`
    /// takes its text first, so `**$5**` is bold and a `$` in a bare URL is part of it. `paragraphColumn` is
    /// where the text of the paragraph's first line starts.
    private static func inlineSpans(in text: String, _ bounds: Range<String.Index>, comments: [Range<String.Index>],
                                    constructs: [String.Index: Construct], paragraphColumn: Int) -> [MathSpan] {
        let scalars = text.unicodeScalars
        var spans: [MathSpan] = []
        var nextComment = 0
        var index = bounds.lowerBound
        while index < bounds.upperBound {
            while nextComment < comments.count, comments[nextComment].upperBound <= index {
                nextComment += 1
            }
            if nextComment < comments.count, comments[nextComment].lowerBound <= index {
                index = comments[nextComment].upperBound
                continue
            }
            // One that runs past `bounds` doesn't count, as in a highlight that ends inside it.
            if let construct = constructs[index], construct.range.upperBound <= bounds.upperBound {
                if let content = construct.content {
                    spans += inlineSpans(in: text, content, comments: comments, constructs: constructs, paragraphColumn: paragraphColumn)
                }
                index = construct.range.upperBound
                continue
            }
            let scalar = scalars[index]
            let next = scalars.index(after: index)
            if scalar == "\\" {
                index = next < bounds.upperBound && asciiPunctuation.contains(scalars[next]) ? scalars.index(after: next) : next
            } else if scalar == "[", next < bounds.upperBound, scalars[next] == "[", let end = wikiLinkEnd(from: index, in: scalars, limit: bounds.upperBound) {
                index = end
            } else if "hHfFw".unicodeScalars.contains(scalar),
                      let end = BareURL.urlEnd(in: scalars, at: index, after: index > scalars.startIndex ? scalars[scalars.index(before: index)] : nil, limit: bounds.upperBound) {
                index = end
            } else if scalar == "=", let highlight = highlight(openingAt: index, in: scalars, limit: bounds.upperBound) {
                spans += inlineSpans(in: text, highlight.content, comments: comments, constructs: constructs, paragraphColumn: paragraphColumn)
                index = highlight.end
            } else if scalar == "$", let span = formula(openingAt: index, before: bounds.upperBound, paragraphColumn: paragraphColumn, in: text) {
                spans.append(span)
                index = span.range.upperBound
            } else {
                index = next
            }
        }
        return spans
    }

    /// A `==highlight==`, which cmark doesn't read, found as Obsidian does: `==` with no space after it, up to the
    /// next `==` with no space before it.
    private static func highlight(openingAt start: String.Index, in scalars: String.UnicodeScalarView,
                                  limit: String.Index) -> (content: Range<String.Index>, end: String.Index)? {
        func isMark(_ index: String.Index) -> Bool {
            index < limit && scalars[index] == "=" && scalars.index(after: index) < limit && scalars[scalars.index(after: index)] == "="
        }
        guard isMark(start) else { return nil }
        let contentStart = scalars.index(start, offsetBy: 2)
        guard contentStart < limit, !isMark(contentStart), !isWhitespace(scalars[contentStart]) else { return nil }
        var index = scalars.index(after: contentStart)
        while index < limit {
            if isMark(index), !isWhitespace(scalars[scalars.index(before: index)]) {
                return (contentStart..<index, scalars.index(index, offsetBy: 2))
            }
            index = scalars.index(after: index)
        }
        return nil
    }

    private static func isWhitespace(_ scalar: Unicode.Scalar) -> Bool {
        scalar.properties.isWhitespace
    }

    private static func formula(openingAt open: String.Index, before limit: String.Index, paragraphColumn: Int, in text: String) -> MathSpan? {
        let scalars = text.unicodeScalars
        var contentStart = scalars.index(after: open)
        let isDouble = contentStart < limit && scalars[contentStart] == "$"
        if isDouble {
            contentStart = scalars.index(after: contentStart)
        } else if contentStart >= limit || scalars[contentStart] == " " || scalars[contentStart] == "\t" {
            return nil
        }

        var index = contentStart
        while index < limit {
            let scalar = scalars[index]
            let next = scalars.index(after: index)
            if scalar == "\\" {
                index = next < limit ? scalars.index(after: next) : next
                continue
            }
            if isLineBreak(scalar), commentEndsParagraph(after: index, paragraphColumn: paragraphColumn, in: scalars, limit: limit) {
                return nil
            }
            if scalar == "$" {
                if isDouble {
                    if next < limit, scalars[next] == "$" {
                        return span(open..<scalars.index(after: next), content: contentStart..<index, kind: .display, in: text)
                    }
                } else {
                    let before = scalars[scalars.index(before: index)]
                    let isDigitNext = next < limit && ("0"..."9").contains(scalars[next])
                    if before != " ", before != "\t", !isDigitNext {
                        return span(open..<next, content: contentStart..<index, kind: .inline, in: text)
                    }
                }
            }
            index = next
        }
        return nil
    }

    /// Whether the line after the break at `index` starts with `%%`, which Obsidian reads as a comment that ends the
    /// paragraph before it, unless the line is indented 4 columns past the paragraph's text and carries it on.
    private static func commentEndsParagraph(after index: String.Index, paragraphColumn: Int,
                                             in scalars: String.UnicodeScalarView, limit: String.Index) -> Bool {
        var start = lineBreakEnd(at: index, in: scalars, limit: limit)
        while start < limit, scalars[start] == " " || scalars[start] == "\t" || scalars[start] == ">" {
            start = scalars.index(after: start)
        }
        guard scalars[start..<limit].prefix(2).elementsEqual("%%".unicodeScalars) else { return false }
        return column(of: start, in: scalars) - paragraphColumn < 4
    }

    private static func span(_ range: Range<String.Index>, content: Range<String.Index>, kind: MathSpan.Kind, in text: String) -> MathSpan {
        let scalars = text.unicodeScalars
        let depth = quoteDepth(before: range.lowerBound, in: scalars)
        var source = ""
        var lineStart = content.lowerBound
        while true {
            var lineEnd = lineStart
            while lineEnd < content.upperBound, !isLineBreak(scalars[lineEnd]) {
                lineEnd = scalars.index(after: lineEnd)
            }
            source += text[lineStart..<lineEnd]
            guard lineEnd < content.upperBound else { break }
            source += "\n"
            let next = lineBreakEnd(at: lineEnd, in: scalars, limit: content.upperBound)
            lineStart = prefixEnd(from: next, depth: depth, in: scalars, limit: content.upperBound)
        }
        return MathSpan(range: range, source: source, kind: kind)
    }

    /// Past the `]]` of a wikilink that starts at `start`, which the formula can't open inside.
    private static func wikiLinkEnd(from start: String.Index, in scalars: String.UnicodeScalarView, limit: String.Index) -> String.Index? {
        var index = scalars.index(start, offsetBy: 2)
        var isEmpty = true
        while index < limit {
            let scalar = scalars[index]
            if scalar == "]" {
                let next = scalars.index(after: index)
                return !isEmpty && next < limit && scalars[next] == "]" ? scalars.index(after: next) : nil
            }
            if scalar == "[" || scalar == "\n" { return nil }
            isEmpty = false
            index = scalars.index(after: index)
        }
        return nil
    }

    // MARK: Lines

    /// Code and HTML blocks, where a line starting with `$$` opens nothing.
    private static func literalBlocks(in markup: Markup, map: SourceMap) -> [Range<String.Index>] {
        if markup is CodeBlock || markup is HTMLBlock {
            return markup.range.flatMap(map.range(of:)).map { [$0] } ?? []
        }
        guard markup.childrenHaveSourceRanges, markup is BlockContainer || markup is ListItemContainer else { return [] }
        return markup.children.flatMap { literalBlocks(in: $0, map: map) }
    }

    /// Ranges in `ranges`' bounds minus `holes`, in order.
    private static func subtracting(_ holes: [Range<String.Index>], from range: Range<String.Index>) -> [Range<String.Index>] {
        var pieces: [Range<String.Index>] = []
        var start = range.lowerBound
        for hole in holes where hole.overlaps(range) {
            if hole.lowerBound > start { pieces.append(start..<hole.lowerBound) }
            start = max(start, hole.upperBound)
        }
        if start < range.upperBound { pieces.append(start..<range.upperBound) }
        return pieces
    }

    /// Where a line's text starts, past indentation, quote marks and list markers.
    static func contentStart(ofLineAt lineStart: String.Index, in scalars: String.UnicodeScalarView) -> String.Index {
        var index = lineStart
        func skip(while predicate: (Unicode.Scalar) -> Bool) {
            while index < scalars.endIndex, predicate(scalars[index]) {
                index = scalars.index(after: index)
            }
        }
        // As many as there are, in any order: a quote inside a list item, or a list item inside a quote.
        while true {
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
            // A marker needs a space after it, or it's text.
            guard index > markerStart, index < scalars.endIndex, scalars[index] == " " || scalars[index] == "\t" else {
                index = markerStart
                break
            }
        }
        skip { $0 == " " || $0 == "\t" }
        return index
    }

    /// The column `index` is at on its line, with tabs stopping every four columns.
    static func column(of index: String.Index, in scalars: String.UnicodeScalarView) -> Int {
        scalars[lineStart(of: index, in: scalars)..<index].reduce(0) { column, scalar in
            scalar == "\t" ? column + 4 - column % 4 : column + 1
        }
    }

    /// What comes before `index` on its line, with list markers turned into spaces: the indentation and quote marks
    /// that keep a line in the same quote, callout or list item as the line `index` is on.
    static func containerIndent(before index: String.Index, in scalars: String.UnicodeScalarView) -> String.UnicodeScalarView {
        var indent = String.UnicodeScalarView()
        for scalar in scalars[lineStart(of: index, in: scalars)..<index] {
            indent.append(scalar == ">" || scalar == "\t" ? scalar : " ")
        }
        return indent
    }

    private static func lineStart(of index: String.Index, in scalars: String.UnicodeScalarView) -> String.Index {
        var start = index
        while start > scalars.startIndex, !isLineBreak(scalars[scalars.index(before: start)]) {
            start = scalars.index(before: start)
        }
        return start
    }

    /// How many `>` of quotes and callouts come before `index` on its line, which a formula's later lines repeat.
    private static func quoteDepth(before index: String.Index, in scalars: String.UnicodeScalarView) -> Int {
        let start = lineStart(of: index, in: scalars)
        let end = min(index, contentStart(ofLineAt: start, in: scalars))
        return scalars[start..<end].filter { $0 == ">" }.count
    }

    /// Past the indentation and up to `depth` quote marks that start the line at `lineStart`.
    private static func prefixEnd(from lineStart: String.Index, depth: Int, in scalars: String.UnicodeScalarView, limit: String.Index) -> String.Index {
        var index = lineStart
        var marks = 0
        while index < limit {
            let scalar = scalars[index]
            guard scalar == " " || scalar == "\t" || (scalar == ">" && marks < depth) else { break }
            if scalar == ">" { marks += 1 }
            index = scalars.index(after: index)
        }
        return index
    }

    private static func contentEnd(ofLineAt lineStart: String.Index, in scalars: String.UnicodeScalarView) -> String.Index {
        var index = lineStart
        while index < scalars.endIndex, !isLineBreak(scalars[index]) {
            index = scalars.index(after: index)
        }
        return index
    }

    /// Past the line break at `index`. CRLF counts as one.
    static func lineBreakEnd(at index: String.Index, in scalars: String.UnicodeScalarView, limit: String.Index) -> String.Index {
        let next = scalars.index(after: index)
        if scalars[index] == "\r", next < limit, scalars[next] == "\n" {
            return scalars.index(after: next)
        }
        return next
    }

    static func isLineBreak(_ scalar: Unicode.Scalar) -> Bool {
        scalar == "\n" || scalar == "\r"
    }

    /// What a backslash escapes in CommonMark.
    private static let asciiPunctuation = Set("!\"#$%&'()*+,-./:;<=>?@[\\]^_`{|}~".unicodeScalars)
}

private extension Markdown.Table {
    /// False under a paragraph cmark-gfm split off above the header, whose cells then count from the paragraph's
    /// first line as if it were the note's.
    var headHasSourceRanges: Bool {
        guard indexInParent > 0, let above = parent?.child(at: indexInParent - 1) else { return true }
        return above.childrenHaveSourceRanges
    }
}

private extension Substring {
    func trimmingSuffix(while predicate: (Character) -> Bool) -> Substring {
        var result = self
        while let last = result.last, predicate(last) {
            result.removeLast()
        }
        return result
    }
}
