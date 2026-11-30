import Foundation
import Markdown

public struct InlineStyle: OptionSet, Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let bold = InlineStyle(rawValue: 1 << 0)
    public static let italic = InlineStyle(rawValue: 1 << 1)
    public static let strikethrough = InlineStyle(rawValue: 1 << 2)
}

/// A piece of inline text with a single kind and style. Nested Markdown gets flattened into these.
public struct InlineRun: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case text
        case code
        case link(destination: String)
        case wikiLink(WikiLink)
        case tag(String)
        case lineBreak
        /// An image shown in the line, or another embed where a block can't go, as in a table cell.
        case embed(Embed)
        /// A formula, whose TeX is the run's text. `isDisplay` for `$$…$$` where a block can't go.
        case math(isDisplay: Bool)
    }

    public var text: String
    public var kind: Kind
    public var style: InlineStyle

    public init(text: String, kind: Kind = .text, style: InlineStyle = []) {
        self.text = text
        self.kind = kind
        self.style = style
    }
}

extension [InlineRun] {
    public var plainText: String {
        map { $0.kind == .lineBreak ? " " : $0.text }.joined()
    }
}

public indirect enum Block: Equatable, Sendable {
    case heading(level: Int, runs: [InlineRun])
    case paragraph([InlineRun])
    /// `![[file]]` or `![alt](path)` on a line of its own, or any embed but an image in the middle of a line.
    case embed(Embed)
    case list(ListBlock)
    case quote([Block])
    case callout(Callout)
    case code(language: String?, code: String)
    case table(TableBlock)
    case rule
    case html(String)
    /// A displayed formula: a `$$` block, or `$$…$$` in a paragraph. The TeX.
    case math(String)
    /// A block that `[[Note#^id]]` points to: a paragraph whose last line ends in ` ^id`, or the block right
    /// before a line that holds only `^id`. The id doesn't show.
    case anchored(id: String, block: Block)
}

public struct ListBlock: Equatable, Sendable {
    public struct Item: Equatable, Sendable {
        /// `nil` when the item is not a task.
        public let isDone: Bool?
        public let blocks: [Block]
        /// The `^id` that ends the item's first line, which `[[Note#^id]]` points to. It doesn't show.
        public var blockID: String? = nil
    }

    public let isOrdered: Bool
    public let start: Int
    public let items: [Item]
}

/// `> [!tip] Title` followed by the callout's body.
public struct Callout: Equatable, Sendable {
    public let kind: String
    public let title: [InlineRun]
    public let blocks: [Block]
}

public struct TableBlock: Equatable, Sendable {
    public enum Alignment: Equatable, Sendable {
        case leading, center, trailing
    }

    public let alignments: [Alignment]
    public let header: [[InlineRun]]
    public let rows: [[[InlineRun]]]
}

/// Turns a note into blocks for reading view.
public enum ReadingModel {
    public static func blocks(for note: String) -> [Block] {
        document(for: note).children.flatMap(blocks(from:))
    }

    /// The index in `blocks(for:)` of the top-level block that holds a zero-based line of `note`, counting
    /// the frontmatter, so reading view can scroll to a line found in the note's text. A blank line between
    /// two blocks gives one of them, and a line in the frontmatter the first. `nil` for a note with no blocks.
    public static func blockIndex(containingLine line: Int, in note: String) -> Int? {
        let document = document(for: note)
        // The parser counts lines from 1, after the frontmatter.
        let bodyLine = line - (Frontmatter.find(in: note)?.lineCount ?? 0) + 1
        var index = 0
        for child in document.children {
            let count = blocks(from: child).count
            guard count > 0 else { continue }
            if let end = child.range?.upperBound.line, end >= bodyLine {
                return index + blockOffset(ofLine: bodyLine, in: child)
            }
            index += count
        }
        return index > 0 ? index - 1 : nil
    }

    /// The note's body as Markdown, without its `%%comments%%`, and with its formulas carried past the parse
    /// (see `MathMarkup`). Line breaks stay, so lines keep their numbers.
    private static func document(for note: String) -> Document {
        let body = String(Frontmatter.body(of: note))
        guard body.contains("%%") || body.contains("$") else { return Document(parsing: body) }
        let parsed = ParsedNote(body, detectsFrontmatter: false, readsMath: true)
        let comments = parsed.comments()
        guard !comments.isEmpty || !parsed.math.isEmpty else { return parsed.document }
        return Document(parsing: MathMarkup.readingText(body, math: parsed.math, comments: comments))
    }

    private static func blocks(from markup: Markup) -> [Block] {
        // A line that holds only `^id`, after a blank line, names the block before it.
        if markup.indexInParent > 0, loneBlockID(in: markup) != nil {
            return []
        }
        return anchoringLast(ownBlocks(from: markup), before: nextSibling(of: markup))
    }

    private static func ownBlocks(from markup: Markup) -> [Block] {
        switch markup {
        case let heading as Heading:
            return [.heading(level: heading.level, runs: runs(in: heading))]

        case let paragraph as Paragraph:
            let (runs, id) = paragraphRuns(in: paragraph)
            return anchoringFirst(paragraphBlocks(runs), to: id)

        case let list as UnorderedList:
            return [.list(ListBlock(isOrdered: false, start: 1, items: list.listItems.map(item(from:))))]

        case let list as OrderedList:
            return [.list(ListBlock(isOrdered: true, start: Int(list.startIndex), items: list.listItems.map(item(from:))))]

        case let quote as BlockQuote:
            if let (callout, id) = callout(from: quote) {
                return anchoringFirst([.callout(callout)], to: id)
            }
            return [.quote(quote.children.flatMap(blocks(from:)))]

        case let code as CodeBlock:
            if let source = MathMarkup.blockSource(info: code.language) {
                return [.math(source)]
            }
            let language = code.language.flatMap { $0.isEmpty ? nil : $0 }
            return [.code(language: language, code: code.code.trimmingSuffix(while: \.isNewline))]

        case let table as Markdown.Table:
            var table = tableBlock(from: table)
            guard let id = removeBlockIDRow(from: &table) else { return [.table(table)] }
            return [.anchored(id: id, block: .table(table))]

        case is ThematicBreak:
            return [.rule]

        case let html as HTMLBlock:
            return [.html(html.rawHTML)]

        default:
            return markup.children.flatMap(blocks(from:))
        }
    }

    private static func item(from item: Markdown.ListItem) -> ListBlock.Item {
        var blocks = item.children.flatMap(blocks(from:))
        var blockID: String?
        if case .anchored(let id, let paragraph) = blocks.first, case .paragraph = paragraph {
            blockID = id
            blocks[0] = paragraph
        }
        return ListBlock.Item(isDone: item.checkbox.map { $0 == .checked }, blocks: blocks, blockID: blockID)
    }

    /// The callout, and the `^id` that ends its title when the title's paragraph holds only that line.
    private static func callout(from quote: BlockQuote) -> (Callout, blockID: String?)? {
        guard let first = quote.child(at: 0) as? Paragraph else { return nil }
        var runs = runs(in: first)
        guard let head = runs.first, head.kind == .text,
              let match = head.text.prefixMatch(of: /\[!(?<kind>[A-Za-z][\w-]*)\][+-]?[ \t]*/) else { return nil }

        runs[0].text = String(head.text[match.range.upperBound...])
        let lineEnd = runs.firstIndex { $0.kind == .lineBreak } ?? runs.endIndex
        var title = Array(runs[..<lineEnd])
        let titleID = lineEnd == runs.endIndex ? removeBlockID(from: &title) : nil
        title.removeAll { $0.text.isEmpty }
        let firstLines = lineEnd < runs.endIndex ? Array(runs[runs.index(after: lineEnd)...]) : []

        var body: [Block] = []
        if !firstLines.isEmpty {
            var lines = firstLines
            let id = removeBlockID(from: &lines)
            body = anchoringLast(anchoringFirst(paragraphBlocks(lines), to: id), before: quote.child(at: 1))
        }
        body += quote.children.dropFirst().flatMap(blocks(from:))
        return (Callout(kind: match.output.kind.lowercased(), title: title, blocks: body), titleID)
    }

    private static func tableBlock(from table: Markdown.Table) -> TableBlock {
        let alignments: [TableBlock.Alignment] = table.columnAlignments.map { alignment in
            switch alignment {
            case .center: .center
            case .right: .trailing
            default: .leading
            }
        }
        return TableBlock(
            alignments: alignments,
            header: table.head.cells.map { runs(in: $0) },
            rows: table.body.rows.map { row in row.cells.map { runs(in: $0) } }
        )
    }

    // MARK: Inline

    static func runs(in markup: Markup) -> [InlineRun] {
        var builder = InlineBuilder()
        for child in markup.children {
            builder.add(child, style: [])
        }
        builder.flush()
        return builder.runs
    }
}

/// cmark splits plain text at brackets, so `[[link]]` can arrive as several Text nodes.
/// The text is buffered and scanned once per style run for wikilinks, tags and bare URLs.
private struct InlineBuilder {
    var runs: [InlineRun] = []
    private var pendingText = ""
    private var pendingStyle: InlineStyle = []
    /// Where inline HTML sits in `pendingText`, by UTF-8 offset.
    private var pendingHTML: [Range<Int>] = []

    mutating func add(_ markup: Markup, style: InlineStyle) {
        switch markup {
        case let text as Markdown.Text:
            appendText(text.string, style: style)
        case is SoftBreak, is LineBreak:
            // A formula over two lines stays one.
            if MathMarkup.isOpen(pendingText) {
                appendText(String(MathMarkup.lineBreak), style: pendingStyle)
                return
            }
            // Obsidian shows single line breaks by default ("Strict line breaks" is off).
            append(InlineRun(text: "\n", kind: .lineBreak, style: style))
        case let code as InlineCode:
            append(InlineRun(text: code.code, kind: .code, style: style))
        case is Emphasis:
            addChildren(of: markup, style: style.union(.italic))
        case is Strong:
            addChildren(of: markup, style: style.union(.bold))
        case is Strikethrough:
            addChildren(of: markup, style: style.union(.strikethrough))
        case let link as Markdown.Link:
            append(InlineRun(text: MathMarkup.restoringSource(link.plainText), kind: .link(destination: link.destination ?? ""), style: style))
        case let image as Markdown.Image:
            if let source = image.source, !source.isEmpty {
                let embed = Embed(markdownDestination: source, alt: image.plainText)
                append(InlineRun(text: embed.displayText, kind: .embed(embed), style: style))
            } else {
                appendText(image.plainText, style: style)
            }
        case let html as InlineHTML:
            // Shown as written, and scanned with the text around it, so `[[Note|<b>x</b>]]` stays a link.
            appendText(html.rawHTML, style: style, isHTML: true)
        default:
            addChildren(of: markup, style: style)
        }
    }

    mutating func flush() {
        guard !pendingText.isEmpty else { return }
        let utf8 = pendingText.utf8
        for part in MathMarkup.parts(of: pendingText) {
            switch part {
            case .math(let source, let isDisplay):
                runs.append(InlineRun(text: source, kind: .math(isDisplay: isDisplay), style: pendingStyle))
            case .text(let range):
                // The HTML inside the piece, by its own UTF-8 offsets.
                let start = utf8.distance(from: utf8.startIndex, to: range.lowerBound)
                let end = utf8.distance(from: utf8.startIndex, to: range.upperBound)
                let html = pendingHTML.filter { $0.lowerBound >= start && $0.upperBound <= end }.map { ($0.lowerBound - start)..<($0.upperBound - start) }
                appendPieces(of: String(pendingText[range]), html: html)
            }
        }
        pendingText = ""
        pendingHTML = []
    }

    private mutating func appendPieces(of text: String, html offsets: [Range<Int>]) {
        let utf8 = text.utf8
        let html = offsets.map { utf8.index(utf8.startIndex, offsetBy: $0.lowerBound)..<utf8.index(utf8.startIndex, offsetBy: $0.upperBound) }
        for piece in InlineScanner.pieces(of: text, html: html) {
            switch piece {
            case .text(let text):
                runs.append(InlineRun(text: text, style: pendingStyle))
            case .match(.wikiLink(let link)) where link.isEmbed:
                let embed = Embed(link)
                runs.append(InlineRun(text: embed.displayText, kind: .embed(embed), style: pendingStyle))
            case .match(.wikiLink(let link)):
                runs.append(InlineRun(text: link.displayText, kind: .wikiLink(link), style: pendingStyle))
            case .match(.tag(let name)):
                runs.append(InlineRun(text: "#" + name, kind: .tag(name), style: pendingStyle))
            case .match(.url(let url)):
                runs.append(InlineRun(text: url.text, kind: .link(destination: url.destination), style: pendingStyle))
            }
        }
    }

    private mutating func addChildren(of markup: Markup, style: InlineStyle) {
        for child in markup.children {
            add(child, style: style)
        }
    }

    private mutating func appendText(_ text: String, style: InlineStyle, isHTML: Bool = false) {
        if style != pendingStyle {
            flush()
            pendingStyle = style
        }
        let start = pendingText.utf8.count
        pendingText += text
        if isHTML {
            pendingHTML.append(start..<pendingText.utf8.count)
        }
    }

    private mutating func append(_ run: InlineRun) {
        flush()
        runs.append(run)
    }
}

extension String {
    func trimmingSuffix(while predicate: (Character) -> Bool) -> String {
        var result = self
        while let last = result.last, predicate(last) {
            result.removeLast()
        }
        return result
    }
}
