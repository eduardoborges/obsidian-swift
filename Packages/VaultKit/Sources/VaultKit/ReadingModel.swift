import Foundation
import Markdown

public struct InlineStyle: OptionSet, Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let bold = InlineStyle(rawValue: 1 << 0)
    public static let italic = InlineStyle(rawValue: 1 << 1)
    public static let strikethrough = InlineStyle(rawValue: 1 << 2)
    /// From HTML: `<u>` and `<ins>`, `<sup>`, `<sub>` and `<kbd>`.
    public static let underline = InlineStyle(rawValue: 1 << 3)
    public static let superscript = InlineStyle(rawValue: 1 << 4)
    public static let `subscript` = InlineStyle(rawValue: 1 << 5)
    public static let keyboard = InlineStyle(rawValue: 1 << 6)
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
        /// A footnote reference, whose number is the run's text.
        case footnote(FootnoteMark)
    }

    public var text: String
    public var kind: Kind
    public var style: InlineStyle
    /// Set for text between `==` marks, or in a `<mark>`.
    public var highlight: HighlightColor?
    /// From the style of a `<span>` around the text.
    public var color: CSSColor?
    public var background: CSSColor?
    /// Set on text the find bar's query matches, in reading view.
    public var findMark: FindMark?

    public init(text: String, kind: Kind = .text, style: InlineStyle = [], highlight: HighlightColor? = nil) {
        self.text = text
        self.kind = kind
        self.style = style
        self.highlight = highlight
    }
}

extension [InlineRun] {
    /// The text as it reads, without footnote numbers.
    public var plainText: String {
        map { run in
            switch run.kind {
            case .lineBreak: " "
            case .footnote: ""
            default: run.text
            }
        }.joined()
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
    /// The note's footnotes, in the order it refers to them, after everything else.
    case footnotes([Footnote])
    /// HTML's `<details>`: a disclosure that shows `blocks` under its summary.
    case details(summary: [InlineRun], blocks: [Block], isOpen: Bool)
    /// A code block or HTML, which shows its text as written, with the find bar's matches in it. Only
    /// `ReadingFind.mark` makes one.
    case found(Block, ranges: [FindRange])
    /// An embedded note with the find bar's matches in what it shows: its header's title and its blocks. Only
    /// `ReadingFind.mark` makes one.
    case foundInEmbed(Embed, title: [FindRange], blocks: [Block])
}

public struct ListBlock: Equatable, Sendable {
    public struct Item: Equatable, Sendable {
        /// `nil` when the item is not a task. Any character in the box but a space counts as done, as in Obsidian.
        public let isDone: Bool?
        public let blocks: [Block]
        /// The `^id` that ends the item's first line, which `[[Note#^id]]` points to. It doesn't show.
        public var blockID: String? = nil
        /// The zero-based line the item starts on in the note, frontmatter included, where its task's box is.
        public var line: Int? = nil
    }

    public let isOrdered: Bool
    public let start: Int
    public let items: [Item]
}

/// `> [!tip] Title` followed by the callout's body.
public struct Callout: Equatable, Sendable {
    public let kind: String
    public let title: [InlineRun]
    public var blocks: [Block]
    /// The sign after the type, `+` or `-`, which makes the callout foldable.
    public var fold: CalloutFold? = nil
    /// The zero-based line the callout starts on in the note, frontmatter included, which its fold goes by.
    public var line: Int? = nil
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
    /// With `strictLineBreaks`, Obsidian's Strict line breaks setting, a single line break shows as a space. Without
    /// `readsFootnotes`, as in a table the editor draws, footnote references and inline footnotes stay as written.
    public static func blocks(for note: String, strictLineBreaks: Bool = false, readsFootnotes: Bool = true) -> [Block] {
        blocksWithLines(for: note, strictLineBreaks: strictLineBreaks, readsFootnotes: readsFootnotes).blocks
    }

    /// `blocks(for:)`, with the zero-based line of the note, frontmatter included, that each block starts on, which
    /// tells reading view which heading a fold is on.
    public static func blocksWithLines(for note: String, strictLineBreaks: Bool = false, readsFootnotes: Bool = true) -> (blocks: [Block], lines: [Int]) {
        // The parser reads the body, so its lines count from the body's first one.
        let frontmatterLines = Frontmatter.find(in: note)?.lineCount ?? 0
        var found: [Block] = []
        var lines: [Int] = []
        let (body, definitions) = Footnotes.extract(from: String(Frontmatter.body(of: note)))
        let (document, source) = parse(body: body)
        $softBreaksAreSpaces.withValue(strictLineBreaks) {
            $footnoteLabels.withValue(readsFootnotes ? Set(definitions.map { Footnotes.key(of: $0.label) }) : nil) {
                $parsedSource.withValue(SourceMap(text: source)) {
                    for child in document.children {
                        let own = blocks(from: child)
                        found += own
                        let line = (child.range?.lowerBound.line ?? 1) - 1 + frontmatterLines
                        lines += repeatElement(line, count: own.count)
                    }
                }
                let numbered = Footnotes.number(found, definitions: definitions) { definition in
                    let (document, source) = parse(body: definition.text)
                    let parsed = $parsedSource.withValue(SourceMap(text: source)) {
                        document.children.flatMap(blocks(from:))
                    }
                    // Its lines are the note's from the one it starts on. A task or callout can't be found on that
                    // first line, after the label, so nothing there toggles.
                    return parsed.map { $0.mappingLines { $0 == 0 ? nil : $0 + definition.line } }
                }
                found = numbered.blocks
                if !numbered.footnotes.isEmpty {
                    found.append(.footnotes(numbered.footnotes))
                    let line = definitions.map(\.line).min().map { $0 + frontmatterLines } ?? lines.last ?? frontmatterLines
                    lines.append(line)
                }
            }
        }
        return (frontmatterLines == 0 ? found : found.map { $0.movingLines(by: frontmatterLines) }, lines)
    }

    /// The index in `blocks(for:)` of the top-level block that holds a zero-based line of `note`, counting
    /// the frontmatter, so reading view can scroll to a line found in the note's text. A blank line between
    /// two blocks gives one of them, and a line in the frontmatter the first. `nil` for a note with no blocks.
    public static func blockIndex(containingLine line: Int, in note: String) -> Int? {
        let document = parse(body: Footnotes.extract(from: String(Frontmatter.body(of: note))).text).document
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

    /// The note's body as Markdown, without its `%%comments%%`, with its formulas carried past the parse (see
    /// `MathMarkup`) and its setext underlines read as Obsidian reads them (see `SetextHeadings`), and the text the
    /// parser read. Line breaks stay, so lines keep their numbers.
    private static func parse(body: String) -> (document: Document, source: String) {
        var source = body
        if body.contains("%%") || body.contains("$") {
            let parsed = ParsedNote(body, detectsFrontmatter: false, readsMath: true)
            source = MathMarkup.readingText(body, math: parsed.math, comments: parsed.comments())
        }
        let (document, text) = SetextHeadings.parse(source, keepsLength: false) { Document(parsing: $0, options: .disableSmartOpts) }
        return (document, text)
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
            // An HTML comment hides text from reading view, as Obsidian's help suggests.
            let shown = html.rawHTML.replacing(/<!--[\s\S]*?(?:-->|$)/, with: "")
            guard !shown.allSatisfy(\.isWhitespace) else { return [] }
            return HTMLSubset.blocks(from: shown) ?? [.html(shown)]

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
        // cmark reads only ` `, `x` and `X` as a task's box, so a box like `[/]` is still in the text.
        let isDone = item.checkbox.map { $0 == .checked } ?? removeTaskBox(from: &blocks).map { $0 != " " }
        let line = item.range.map { $0.lowerBound.line - 1 }
        return ListBlock.Item(isDone: isDone, blocks: blocks, blockID: blockID, line: line)
    }

    /// Takes the box off the start of an item's first paragraph and returns the character in it.
    private static func removeTaskBox(from blocks: inout [Block]) -> Character? {
        guard case .paragraph(var runs) = blocks.first, let first = runs.first, first.kind == .text,
              let box = TaskBox.match(Substring(first.text)) else { return nil }
        runs[0].text = String(first.text.utf16.dropFirst(box.length)) ?? ""
        if runs[0].text.isEmpty {
            runs.removeFirst()
        }
        blocks[0] = .paragraph(runs)
        return box.status
    }

    /// The callout, and the `^id` that ends its title when the title's paragraph holds only that line.
    private static func callout(from quote: BlockQuote) -> (Callout, blockID: String?)? {
        guard let first = quote.child(at: 0) as? Paragraph else { return nil }
        var runs = runs(in: first)
        guard let head = runs.first, head.kind == .text,
              let match = head.text.prefixMatch(of: /\[!(?<kind>[A-Za-z][\w-]*)\](?<sign>[+-]?)[ \t]*/) else { return nil }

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
        let fold = CalloutFold(rawValue: String(match.output.sign))
        let line = quote.range.map { $0.lowerBound.line - 1 }
        return (Callout(kind: match.output.kind.lowercased(), title: title, blocks: body, fold: fold, line: line), titleID)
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
        let runs = Highlights.apply(to: builder.runs)
        return EscapedMarks.restoring(footnoteLabels.map { Footnotes.mark(runs, labels: $0) } ?? runs)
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
    /// Where a character a backslash escaped sits in `pendingText`, by UTF-8 offset. cmark drops the backslash.
    private var pendingEscapes: [Int] = []
    /// The inline HTML tags open so far, like `<b>` or `<span style="color:red">`, each with what it does.
    private var openTags: [(name: String, decoration: HTMLSubset.Decoration)] = []

    mutating func add(_ markup: Markup, style: InlineStyle) {
        switch markup {
        case let text as Markdown.Text:
            let escapes = ReadingModel.escapedOffsets(in: text)
            appendText(text.string, style: style)
            let start = pendingText.utf8.count - text.string.utf8.count
            pendingEscapes += escapes.map { start + $0 }
        case is SoftBreak, is LineBreak:
            // A formula over two lines stays one.
            if MathMarkup.isOpen(pendingText) {
                appendText(String(MathMarkup.lineBreak), style: pendingStyle)
                return
            }
            // Obsidian shows single line breaks by default ("Strict line breaks" is off). A soft break shown as a
            // space keeps its kind, which tells a callout's title from its body.
            let showsSpace = markup is SoftBreak && ReadingModel.softBreaksAreSpaces
            append(InlineRun(text: showsSpace ? " " : "\n", kind: .lineBreak, style: style))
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
        case let html as InlineHTML where html.rawHTML.hasPrefix("<!--"):
            break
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
                emit(InlineRun(text: source, kind: .math(isDisplay: isDisplay), style: pendingStyle))
            case .text(let range):
                // The HTML and escapes inside the piece, by its own UTF-8 offsets.
                let start = utf8.distance(from: utf8.startIndex, to: range.lowerBound)
                let end = utf8.distance(from: utf8.startIndex, to: range.upperBound)
                let html = pendingHTML.filter { $0.lowerBound >= start && $0.upperBound <= end }.map { ($0.lowerBound - start)..<($0.upperBound - start) }
                let escapes = pendingEscapes.filter { $0 >= start && $0 < end }.map { $0 - start }
                appendPieces(of: String(pendingText[range]), html: html, escapes: escapes)
            }
        }
        pendingText = ""
        pendingHTML = []
        pendingEscapes = []
    }

    private mutating func appendPieces(of text: String, html offsets: [Range<Int>], escapes: [Int]) {
        let utf8 = text.utf8
        let html = offsets.map { utf8.index(utf8.startIndex, offsetBy: $0.lowerBound)..<utf8.index(utf8.startIndex, offsetBy: $0.upperBound) }
        let escaped = escapes.map { utf8.index(utf8.startIndex, offsetBy: $0) }
        for (range, piece) in InlineScanner.rangedPieces(of: text, html: html, escaped: escaped) {
            switch piece {
            case .text:
                appendSplittingTags(text, range: range, html: html, escaped: escaped)
            case .match(.wikiLink(let link)) where link.isEmbed:
                let embed = Embed(link)
                emit(InlineRun(text: embed.displayText, kind: .embed(embed), style: pendingStyle))
            case .match(.wikiLink(let link)):
                // A tag in a link's text, as in `[[Note|<b>x</b>]]`, stays part of it.
                emit(InlineRun(text: link.displayText, kind: .wikiLink(link), style: pendingStyle))
            case .match(.tag(let name)):
                emit(InlineRun(text: "#" + name, kind: .tag(name), style: pendingStyle))
            case .match(.url(let url)):
                emit(InlineRun(text: url.text, kind: .link(destination: url.destination), style: pendingStyle))
            }
        }
    }

    /// The text in `range`, with the inline tags in it taken out and doing what they do.
    private mutating func appendSplittingTags(_ text: String, range: Range<String.Index>, html: [Range<String.Index>], escaped: [String.Index]) {
        var cursor = range.lowerBound
        for tag in html where range.lowerBound <= tag.lowerBound && tag.upperBound <= range.upperBound {
            if cursor < tag.lowerBound {
                emit(InlineRun(text: EscapedMarks.hiding(text[cursor..<tag.lowerBound], escaped: escaped), style: pendingStyle))
            }
            cursor = tag.upperBound
            switch HTMLSubset.inlineEffect(of: String(text[tag])) {
            case .open(let name, let decoration):
                openTags.append((name, decoration))
            case .close(let name):
                if let index = openTags.lastIndex(where: { $0.name == name }) {
                    openTags.removeSubrange(index...)
                }
            case .run(var run):
                run.style = pendingStyle
                emit(run)
            case .shown:
                emit(InlineRun(text: String(text[tag]), style: pendingStyle))
            }
        }
        if cursor < range.upperBound {
            emit(InlineRun(text: EscapedMarks.hiding(text[cursor..<range.upperBound], escaped: escaped), style: pendingStyle))
        }
    }

    /// Adds a run, styled by the HTML tags open around it. Text next to text styled the same joins it.
    private mutating func emit(_ run: InlineRun) {
        let run = openTags.reduce(HTMLSubset.Decoration()) { $0.adding($1.decoration) }.applied(to: run)
        if let last = runs.last, last.kind == .text, run.kind == .text, last.withText(run.text) == run {
            runs[runs.count - 1].text += run.text
        } else {
            runs.append(run)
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
        emit(run)
    }
}

extension Block {
    /// The block with its list items' and callouts' lines moved down by `offset`.
    func movingLines(by offset: Int) -> Block {
        mappingLines { $0 + offset }
    }

    /// The block with each list item's and callout's line changed by `transform`, which can take it away.
    func mappingLines(_ transform: (Int) -> Int?) -> Block {
        switch self {
        case .list(let list):
            let items = list.items.map { item in
                ListBlock.Item(
                    isDone: item.isDone, blocks: item.blocks.map { $0.mappingLines(transform) },
                    blockID: item.blockID, line: item.line.flatMap(transform)
                )
            }
            return .list(ListBlock(isOrdered: list.isOrdered, start: list.start, items: items))
        case .quote(let blocks):
            return .quote(blocks.map { $0.mappingLines(transform) })
        case .callout(let callout):
            var moved = callout
            moved.blocks = callout.blocks.map { $0.mappingLines(transform) }
            moved.line = callout.line.flatMap(transform)
            return .callout(moved)
        case .anchored(let id, let block):
            return .anchored(id: id, block: block.mappingLines(transform))
        case .footnotes(let footnotes):
            return .footnotes(footnotes.map { footnote in
                Footnote(number: footnote.number, label: footnote.label, blocks: footnote.blocks.map { $0.mappingLines(transform) },
                         referenceBlock: footnote.referenceBlock)
            })
        default:
            return self
        }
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
