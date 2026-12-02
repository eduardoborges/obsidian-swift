import Foundation
import Markdown

/// What the visual editor hides, styles and draws for a note. The text itself never changes,
/// so the file on disk stays plain Markdown that Obsidian reads as is.
public struct LivePreview: Equatable, Sendable {
    public struct HiddenSyntax: Equatable, Sendable {
        public let range: NSRange
        /// The syntax shows while the caret is inside this range. `nil` keeps it hidden for good,
        /// as with a list's indentation and a callout's `>`.
        public let revealRange: NSRange?
        /// Also reveal with the caret at the very start of `revealRange` (line-level syntax).
        public let revealsAtStart: Bool
        /// Also reveal with the caret at the very end of `revealRange`, where the caret is still in a drawn code
        /// block: on its last line, or where typing goes on in a block nothing closes.
        public let revealsAtEnd: Bool
        /// Whole lines that take no height while hidden: code fences and the frontmatter.
        /// Other syntax can fill a line too (`- ` on an empty item), but that line has to stay.
        public let foldsLines: Bool
        /// The box of a numbered task, `[ ] ` after `1. `. The number shows, so the editor draws the checkbox where
        /// the box is, and the box keeps room for it.
        public let holdsCheckbox: Bool
        /// The `#` before a heading or block in a wikilink, which the editor draws as `LinkSubpath.separator`, so
        /// `[[Note#Plan]]` reads `Note › Plan` as in reading view.
        public let holdsSubpathSeparator: Bool
        /// A list item's, heading's or quote's marker at the start of its line. While it's hidden, a caret that lands
        /// in it goes on to the text after it (see `LivePreview.snappedCaret(_:movingBackward:leaving:)`).
        public let isLineMarker: Bool

        init(
            range: NSRange, revealRange: NSRange?, revealsAtStart: Bool, revealsAtEnd: Bool = false,
            foldsLines: Bool = false, holdsCheckbox: Bool = false, holdsSubpathSeparator: Bool = false, isLineMarker: Bool = false
        ) {
            self.range = range
            self.revealRange = revealRange
            self.revealsAtStart = revealsAtStart
            self.revealsAtEnd = revealsAtEnd
            self.foldsLines = foldsLines
            self.holdsCheckbox = holdsCheckbox
            self.holdsSubpathSeparator = holdsSubpathSeparator
            self.isLineMarker = isLineMarker
        }

        /// The same syntax with `transform` applied to its ranges.
        func mapRanges(_ transform: (NSRange) -> NSRange) -> Self {
            Self(
                range: transform(range), revealRange: revealRange.map(transform), revealsAtStart: revealsAtStart,
                revealsAtEnd: revealsAtEnd, foldsLines: foldsLines, holdsCheckbox: holdsCheckbox,
                holdsSubpathSeparator: holdsSubpathSeparator, isLineMarker: isLineMarker
            )
        }

        /// False while `selection` is the caret or selection and touches `revealRange`.
        public func isHidden(for selection: NSRange) -> Bool {
            guard let revealRange else { return true }
            return !LivePreview.selection(selection, touches: revealRange, includingStart: revealsAtStart, includingEnd: revealsAtEnd)
        }

        /// Whether a caret can't stop in this syntax: it never shows, or it's a line marker `isHidden` says is hidden.
        func keepsCaretOut(_ isHidden: (Self) -> Bool) -> Bool {
            revealRange == nil || (isLineMarker && isHidden(self))
        }
    }

    public struct Block: Equatable, Sendable {
        public enum Kind: Equatable, Sendable {
            case heading(level: Int)
            case bullet
            case task(isDone: Bool)
            case ordered
            case quote
            /// `fold` is the sign after the type, which makes the callout foldable.
            case callout(kind: String, fold: CalloutFold? = nil)
            case codeBlock(language: String?)
            case rule
            case table
            case frontmatter
        }

        public let kind: Kind
        /// The lines the block covers, line breaks included. For list items, only the first line.
        public let range: NSRange
        /// The hidden prefix (`- [ ] `, `# `), with a list item's indentation. Bullets and checkboxes are drawn in its
        /// place while it hides. A numbered item's number, or a numbered task's box. For a code block the editor
        /// draws, the opening fence's line.
        public let markerRange: NSRange
        /// Nesting level of a list item, or of a quote or callout inside another one. For a table drawn as a grid,
        /// how many list items hold it.
        public let depth: Int
    }

    public struct Link: Equatable, Sendable {
        public enum Target: Equatable, Sendable {
            case wiki(WikiLink)
            case markdown(String)
            /// A footnote reference, which goes to its definition, or a definition's label, which goes back.
            case footnote(FootnoteLink)
        }

        /// The visible text: the alias, the note name, the Markdown label or the URL.
        public let range: NSRange
        public let target: Target
    }

    public let styles: [SyntaxSpan]
    public let hidden: [HiddenSyntax]
    public let blocks: [Block]
    public let links: [Link]
    public let embeds: [EmbedSpan]
    public let math: [MathSpan]

    public static func analyze(_ text: String) -> LivePreview {
        let note = ParsedNote(text, readsMath: true)
        let inline = InlineScanner.matches(in: text)
        let comments = note.comments()
        let footnotes = Set(Footnotes.DefinitionLabels(in: note, comments: comments).keys(in: [note.document]))
        var analyzer = Analyzer(note: note, comments: comments.map { NSRange($0, in: text) }, footnotes: footnotes)
        analyzer.run(note, inline: inline)
        return LivePreview(
            styles: SyntaxHighlighter.spans(in: note, inline: inline, comments: comments, footnotes: footnotes),
            hidden: analyzer.hidden + analyzer.mathHidden,
            blocks: analyzer.blocks,
            links: analyzer.links,
            embeds: analyzer.embeds,
            math: analyzer.math
        )
    }

    /// The syntax to hide while `selection` is the caret or selection.
    public func hiddenSyntax(for selection: NSRange) -> [HiddenSyntax] {
        hidden.filter { $0.isHidden(for: selection) }
    }

    public func hiddenRanges(for selection: NSRange) -> [NSRange] {
        hiddenSyntax(for: selection).map(\.range)
    }

    /// Moves a caret out of syntax that never shows, like a list's indentation, so typing can't land in it, and out
    /// of the line markers `isHidden` names, so a click or Up/Down that lands in a hidden `- [ ] ` goes on to the
    /// text. Going backward it jumps to the end of the previous line; going forward, past the marker. On the note's
    /// first line there is no line above, so it goes forward instead.
    public func snappedCaret(_ location: Int, movingBackward: Bool, leaving isHidden: (HiddenSyntax) -> Bool = { _ in false }) -> Int {
        var caret = location
        var backward = movingBackward
        // Markers can nest (`> - [ ] `), so keep snapping until the caret settles.
        for _ in 0..<8 {
            guard let marker = hidden.first(where: { $0.range.contains(caret) && $0.keepsCaretOut(isHidden) }) else { break }
            // A marker at the start of the note has no line above, so from there on the caret goes forward. Turning
            // back would put it in the marker it just left, as with `> - ` on the first line.
            backward = backward && marker.range.location > 0
            caret = backward ? marker.range.location - 1 : NSMaxRange(marker.range)
        }
        return caret
    }

    public func isInsideCode(_ location: Int) -> Bool {
        blocks.contains { block in
            switch block.kind {
            case .codeBlock, .frontmatter:
                return location >= block.range.location && location < NSMaxRange(block.range)
            default:
                return false
            }
        }
    }

    /// Whether syntax that never shows, like a callout's `>` and type, ends at `location`.
    public func followsMarkerThatNeverShows(_ location: Int) -> Bool {
        hidden.contains { $0.revealRange == nil && !$0.foldsLines && $0.range.length > 0 && NSMaxRange($0.range) == location }
    }

    static func selection(_ selection: NSRange, touches range: NSRange, includingStart: Bool, includingEnd: Bool = false) -> Bool {
        let start = selection.location
        let end = NSMaxRange(selection)
        let lowerOK = includingStart ? end >= range.location : end > range.location
        let upperOK = includingEnd ? start <= NSMaxRange(range) : start < NSMaxRange(range)
        return lowerOK && upperOK
    }
}

struct Analyzer {
    let text: String
    let nsText: NSString
    let map: SourceMap
    var hidden: [LivePreview.HiddenSyntax] = []
    var blocks: [LivePreview.Block] = []
    var links: [LivePreview.Link] = []
    var embeds: [LivePreview.EmbedSpan] = []
    /// The list items visited, which tell how deep a wikilink embed sits in a list.
    var listItems = ListNesting()
    /// Code, comments and frontmatter, where wikilinks don't apply.
    var excluded: [NSRange] = []
    /// Markdown links and images, whose destinations and labels hold no bare URL of their own.
    var linkRanges: [NSRange] = []
    /// Tables, where a `|` ends a bare URL along with its cell.
    var tables: [NSRange] = []
    /// Markdown inside a comment is just text: nothing there hides, links or draws.
    let comments: CommentRanges<Int>
    /// The quote marks of the quote or callout a comment sits in, which stay hidden on the lines the comment covers.
    var quoteMarksInComments: Set<NSRange> = []
    /// The formulas, which hold no Markdown either, and what the editor draws for them, kept apart from the rest.
    let formulas: CommentRanges<Int>
    var math: [LivePreview.MathSpan] = []
    var mathHidden: [LivePreview.HiddenSyntax] = []
    /// The footnote labels the note defines, by `Footnotes.key(of:)`. A reference to another one stays text.
    let footnotes: Set<String>

    init(note: ParsedNote, comments: [NSRange], footnotes: Set<String>) {
        text = note.text
        nsText = text as NSString
        map = note.map
        self.footnotes = footnotes
        self.comments = CommentRanges(ranges: comments.map { $0.location..<NSMaxRange($0) })
        let formulas = note.math.map { NSRange($0.range, in: note.text) }
        self.formulas = CommentRanges(ranges: formulas.map { $0.location..<NSMaxRange($0) })
        excluded = comments + formulas
    }

    mutating func run(_ note: ParsedNote, inline: [InlineMatch]) {
        if let frontmatter = note.frontmatter {
            addFrontmatter(frontmatter)
        }
        visit(note.document, listDepth: 0, quoteDepth: 0)
        addInlineLinks(inline)
        addMath(note.math)
    }

    mutating func addFrontmatter(_ frontmatter: Frontmatter) {
        let range = NSRange(frontmatter.blockRange, in: text)
        hidden.append(.init(range: range, revealRange: range, revealsAtStart: true, foldsLines: true))
        blocks.append(.init(kind: .frontmatter, range: range, markerRange: range, depth: 0))
        excluded.append(range)
    }

    mutating func visit(_ markup: Markup, listDepth: Int, quoteDepth: Int) {
        var childDepth = listDepth
        var childQuoteDepth = quoteDepth

        if let range = markup.range.flatMap(map.range(of:)) {
            let nsRange = NSRange(range, in: text)
            guard !comments.contains(nsRange.location..<NSMaxRange(nsRange)), !formulas.contains(nsRange.location..<NSMaxRange(nsRange)) else { return }
            let before = (hidden: hidden.count, blocks: blocks.count, links: links.count, embeds: embeds.count)
            defer { dropWhatStartsInComments(since: before) }
            switch markup {
            case let heading as Heading:
                addHighlightsAndFootnotes(in: markup, range: range)
                addHeading(level: heading.level, nsRange)
            case is Paragraph, is Markdown.Table.Cell:
                addHighlightsAndFootnotes(in: markup, range: range)
            case is Strong:
                hideDelimiters(of: nsRange, length: 2)
            case is Emphasis:
                hideDelimiters(of: nsRange, length: 1)
            case is Strikethrough:
                hideDelimiters(of: nsRange, length: leadingCount(of: "~", in: nsRange))
            case is InlineCode:
                excluded.append(nsRange)
                hideDelimiters(of: nsRange, length: leadingCount(of: "`", in: nsRange))
            case let link as Markdown.Link:
                linkRanges.append(nsRange)
                addLink(link, nsRange)
            case let image as Markdown.Image:
                linkRanges.append(nsRange)
                if let source = image.source, !source.isEmpty {
                    addEmbed(Embed(markdownDestination: source, alt: image.plainText), nsRange, listDepth: listDepth > 0 ? listDepth - 1 : nil)
                }
            case let code as CodeBlock:
                addCodeBlock(language: code.language, nsRange, isTopLevel: code.parent is Document)
            case is HTMLBlock, is InlineHTML:
                excluded.append(nsRange)
            case is ThematicBreak:
                let line = lineRange(at: nsRange.location)
                hidden.append(.init(range: nsRange, revealRange: line, revealsAtStart: true))
                blocks.append(.init(kind: .rule, range: line, markerRange: nsRange, depth: 0))
            case let table as Markdown.Table:
                tables.append(nsRange)
                // A table Obsidian doesn't draw stays text, with what's in its cells.
                if drawsTable(table), addRenderedTable(nsRange, listDepth: listDepth) { return }
                blocks.append(.init(kind: .table, range: linesRange(nsRange), markerRange: NSRange(location: nsRange.location, length: 0), depth: 0))
            case is BlockQuote:
                addQuote(nsRange, depth: quoteDepth)
                childQuoteDepth = quoteDepth + 1
            case let item as Markdown.ListItem:
                addListItem(item, nsRange, depth: listDepth)
                listItems.add(nsRange, depth: listDepth)
                childDepth = listDepth + 1
            default:
                break
            }
        }

        // An image hides whole, alt text included.
        guard markup.childrenHaveSourceRanges, !(markup is Markdown.Image) else { return }
        for child in markup.children {
            visit(child, listDepth: childDepth, quoteDepth: childQuoteDepth)
        }
    }

    /// A block can start inside a comment and run past it, as when the line after the comment carries on its
    /// list item or quote. What it adds inside the comment stays text.
    /// The same goes for a formula, as when cmark reads a `---` under one as a setext underline.
    private mutating func dropWhatStartsInComments(since counts: (hidden: Int, blocks: Int, links: Int, embeds: Int)) {
        guard !comments.ranges.isEmpty || !formulas.ranges.isEmpty else { return }
        let holds = { [comments, formulas] (location: Int) in comments.holds(location) || formulas.holds(location) }
        hidden.removeAll(from: counts.hidden) { [quoteMarksInComments] in
            holds($0.range.location) && !quoteMarksInComments.contains($0.range)
        }
        blocks.removeAll(from: counts.blocks) { holds($0.range.location) }
        links.removeAll(from: counts.links) { holds($0.range.location) }
        embeds.removeAll(from: counts.embeds) { holds($0.range.location) }
    }

    // MARK: Blocks

    private mutating func addHeading(level: Int, _ range: NSRange) {
        let line = lineRange(at: range.location)
        let marker = match(Patterns.headingMarker, at: range.location, limit: NSMaxRange(line))?.range
        blocks.append(.init(kind: .heading(level: level), range: line, markerRange: marker ?? NSRange(location: range.location, length: 0), depth: 0))
        if let marker {
            // As in Obsidian, the marks show while the caret is anywhere on the heading's line, and always when
            // nothing else is on it.
            let content = lineContent(line)
            let trimmed = { [nsText] (range: NSRange) in nsText.substring(with: range).trimmingCharacters(in: .whitespaces) }
            if trimmed(content) != trimmed(marker) {
                hidden.append(.init(range: marker, revealRange: content, revealsAtStart: true, revealsAtEnd: true, isLineMarker: true))
            }
        } else if let underline = Self.setextUnderline(of: range, in: nsText) {
            // The `===` or `---` line under a setext heading folds away until the caret goes into the heading.
            let heading = NSRange(location: line.location, length: NSMaxRange(underline) - line.location)
            hidden.append(.init(range: underline, revealRange: heading, revealsAtStart: true, foldsLines: true))
        }
    }

    /// The line of `===` or `---` that ends a setext heading, with its line break: the first line after the title's
    /// first that holds only one of them. cmark's range for the heading can reach into the line after it.
    static func setextUnderline(of heading: NSRange, in text: NSString) -> NSRange? {
        var line = text.lineRange(for: NSRange(location: heading.location, length: 0))
        while NSMaxRange(line) < NSMaxRange(heading) {
            line = text.lineRange(for: NSRange(location: NSMaxRange(line), length: 0))
            if Patterns.setextUnderline.firstMatch(in: text as String, options: [.anchored], range: line) != nil {
                return line
            }
        }
        return nil
    }

    private mutating func addCodeBlock(language: String?, _ range: NSRange, isTopLevel: Bool) {
        let block = linesRange(range)
        excluded.append(block)
        let language = language.flatMap { $0.isEmpty ? nil : $0 }
        let opening = lineRange(at: block.location)
        // A block the editor draws, like ```base, has its opening line as its marker: the drawing goes there.
        let isRendered = language.map(LivePreview.renderedCodeLanguages.contains) == true && isFence(opening)
        blocks.append(.init(
            kind: .codeBlock(language: language), range: block,
            markerRange: isRendered ? opening : NSRange(location: block.location, length: 0), depth: 0
        ))
        if isRendered {
            hideRenderedCodeBlock(block, opening: opening, isTopLevel: isTopLevel)
            return
        }

        // Indented code blocks have no fences to hide.
        guard isFence(opening) else { return }
        hidden.append(.init(range: opening, revealRange: block, revealsAtStart: true, foldsLines: true))

        let closing = lineRange(at: max(NSMaxRange(block) - 1, block.location))
        if closing.location > opening.location, isFence(closing) {
            hidden.append(.init(range: closing, revealRange: block, revealsAtStart: true, foldsLines: true))
        }
    }

    /// A quote, or a callout when its first line names a type right after its own `>`. The outermost quote hides
    /// the `>` of every line, its nested quotes' included, so a quote inside another one only hides its callout's
    /// type and draws as a box or bar inside the outer one. As in Obsidian, a quote's `>` shows while the caret is on
    /// its line. A callout's never does, since the editor draws callouts in place.
    private mutating func addQuote(_ range: NSRange, depth: Int) {
        let block = linesRange(range)
        var kind = LivePreview.Block.Kind.quote
        var firstMarker = NSRange(location: block.location, length: 0)
        var isFirstLine = true

        var lines: [NSRange] = []
        nsText.enumerateSubstrings(in: block, options: [.byLines, .substringNotRequired]) { _, lineRange, _, _ in
            lines.append(lineRange)
        }

        for line in lines {
            defer { isFirstLine = false }
            // Lazy continuation lines have no `>` of their own.
            guard var marker = match(Patterns.quoteMarker, at: line.location, limit: NSMaxRange(line))?.range else { continue }
            if isFirstLine, quoteLevels(in: marker) == depth + 1,
               let callout = match(Patterns.calloutMarker, at: NSMaxRange(marker), limit: NSMaxRange(line)) {
                let sign = callout.range(at: 2).length > 0 ? CalloutFold(rawValue: nsText.substring(with: callout.range(at: 2))) : nil
                kind = .callout(kind: nsText.substring(with: callout.range(at: 1)).lowercased(), fold: sign)
                if depth > 0 {
                    hidden.append(.init(range: callout.range, revealRange: nil, revealsAtStart: false))
                }
                marker = NSUnionRange(marker, callout.range)
            }
            if isFirstLine { firstMarker = marker }
            guard depth == 0 else { break }
            if let comment = comments.comment(holding: line.location) {
                marker.length = min(marker.length, quoteMarks(onLine: line, inCommentFrom: comment.lowerBound))
                guard quoteLevels(in: marker) > 0 else { continue }
                quoteMarksInComments.insert(marker)
            }
            if case .quote = kind {
                hidden.append(.init(range: marker, revealRange: line, revealsAtStart: true, revealsAtEnd: true, isLineMarker: true))
            } else {
                hidden.append(.init(range: marker, revealRange: nil, revealsAtStart: false))
            }
        }
        blocks.append(.init(kind: kind, range: block, markerRange: firstMarker, depth: depth))
    }

    /// Whether Obsidian's Live Preview draws the table: at the note's top level, or anywhere in a callout that no
    /// quote holds, since it draws such a callout whole, as reading view does. A table in a list or a quote stays
    /// text there, because its lines start with the list's or the quote's syntax.
    private func drawsTable(_ table: Markdown.Table) -> Bool {
        var outermostQuote: BlockQuote?
        var parent = table.parent
        while let markup = parent {
            if let quote = markup as? BlockQuote {
                outermostQuote = quote
            }
            parent = markup.parent
        }
        guard let quote = outermostQuote else { return table.parent is Document }
        guard quote.parent is Document, let range = quote.range.flatMap(map.range(of:)) else { return false }
        let firstLine = lineRange(at: NSRange(range, in: text).location)
        guard let marker = match(Patterns.quoteMarker, at: firstLine.location, limit: NSMaxRange(firstLine))?.range,
              nsText.substring(with: marker).count(where: { $0 == ">" }) == 1 else { return false }
        return match(Patterns.calloutMarker, at: NSMaxRange(marker), limit: NSMaxRange(firstLine)) != nil
    }

    /// How much of a line that a comment covers is still quote marks: no more `>` than the comment's first line
    /// has before its `%%`, and no more characters than that line has there. Reading view keeps the same (see
    /// `Comments.removing`).
    private func quoteMarks(onLine line: NSRange, inCommentFrom start: Int) -> Int {
        let opening = lineRange(at: start)
        let container = nsText.substring(with: NSRange(location: opening.location, length: start - opening.location))
        let depth = container.count { $0 == ">" }
        var length = 0
        var marks = 0
        while length < (container as NSString).length, length < line.length {
            let character = nsText.character(at: line.location + length)
            if character == UInt16(UInt8(ascii: ">")), marks < depth {
                marks += 1
            } else if character != UInt16(UInt8(ascii: " ")), character != UInt16(UInt8(ascii: "\t")) {
                break
            }
            length += 1
        }
        return length
    }

    /// How many quotes deep a line's `>` marks go.
    private func quoteLevels(in marker: NSRange) -> Int {
        nsText.substring(with: marker).count { $0 == ">" }
    }

    private mutating func addListItem(_ item: Markdown.ListItem, _ range: NSRange, depth: Int) {
        let line = lineRange(at: range.location)
        let isOrdered = item.parent is OrderedList
        let pattern = isOrdered ? Patterns.orderedMarker : Patterns.bulletMarker
        guard let found = match(pattern, at: range.location, limit: NSMaxRange(line)) else { return }
        let marker = found.range

        // Indentation is shown through the paragraph indent instead, so it hides with the marker. Inside a quote it
        // starts after the `>` marks, which the quote already hides.
        let quote = match(Patterns.quoteMarker, at: line.location, limit: range.location)?.range
        let afterQuote = quote.map(NSMaxRange) ?? line.location
        let before = NSRange(location: afterQuote, length: range.location - afterQuote)
        let indentStart = nsText.substring(with: before).allSatisfy { $0 == " " || $0 == "\t" } ? afterQuote : range.location

        // cmark knows only ` `, `x` and `X` in a task's box, and Obsidian takes any character, as in `[/]`.
        let status = found.range(at: 1)
        let kind: LivePreview.Block.Kind = if status.location != NSNotFound {
            .task(isDone: nsText.substring(with: status) != " ")
        } else if let checkbox = item.checkbox {
            .task(isDone: checkbox == .checked)
        } else {
            isOrdered ? .ordered : .bullet
        }

        let indentation = NSRange(location: indentStart, length: range.location - indentStart)
        if indentation.length > 0 {
            hidden.append(.init(range: indentation, revealRange: nil, revealsAtStart: false))
        }
        // As in Obsidian, the marker shows as written while the caret is on a bullet's `-`, or anywhere from a task's
        // `-` or number through its `]`. At the start of the item's text it stays a bullet or a checkbox.
        let revealEnd = status.location != NSNotFound ? NSMaxRange(status) + 1 : marker.location + 1
        let reveal = NSRange(location: marker.location, length: revealEnd - marker.location)
        guard isOrdered else {
            hidden.append(.init(range: marker, revealRange: reveal, revealsAtStart: true, revealsAtEnd: true, isLineMarker: true))
            blocks.append(.init(kind: kind, range: line, markerRange: NSUnionRange(indentation, marker), depth: depth))
            return
        }
        // Ordered lists keep their visible number, so only the indentation and a task's box hide.
        guard status.location != NSNotFound else {
            blocks.append(.init(kind: kind, range: line, markerRange: marker, depth: depth))
            return
        }
        // From `[` through the spacing after `]`.
        let boxWithSpacing = NSRange(location: status.location - 1, length: NSMaxRange(marker) - status.location + 1)
        hidden.append(.init(range: boxWithSpacing, revealRange: reveal, revealsAtStart: true, revealsAtEnd: true, holdsCheckbox: true, isLineMarker: true))
        blocks.append(.init(kind: kind, range: line, markerRange: boxWithSpacing, depth: depth))
    }

    // MARK: Inline

    /// A highlight's marks hide, with its color's emoji, while the caret is outside it. A footnote label stays as
    /// written and links to where its footnote's other end is.
    private mutating func addHighlightsAndFootnotes(in container: Markup, range: Range<String.Index>) {
        let isExcluded = { [comments, formulas, text] (index: String.Index) in
            let location = text.utf16.distance(from: text.startIndex, to: index)
            return comments.holds(location) || formulas.holds(location)
        }
        for pair in Highlights.pairs(in: container, range: range, text: text, map: map, isExcluded: isExcluded) {
            let whole = NSRange(pair.whole, in: text)
            hidden.append(.init(range: NSRange(pair.opening, in: text), revealRange: whole, revealsAtStart: false))
            hidden.append(.init(range: NSRange(pair.closing, in: text), revealRange: whole, revealsAtStart: false))
        }
        for label in Footnotes.labels(in: container, range: range, text: text, map: map, defined: footnotes, isExcluded: isExcluded) {
            links.append(.init(range: NSRange(label.range, in: text), target: .footnote(label.link)))
        }
    }

    private mutating func hideDelimiters(of range: NSRange, length: Int) {
        guard length > 0, range.length >= 2 * length else { return }
        hidden.append(.init(range: NSRange(location: range.location, length: length), revealRange: range, revealsAtStart: false))
        hidden.append(.init(range: NSRange(location: NSMaxRange(range) - length, length: length), revealRange: range, revealsAtStart: false))
    }

    private mutating func addLink(_ link: Markdown.Link, _ range: NSRange) {
        guard range.length > 0 else { return }
        // An autolink, `<https://…>`, has no brackets to hide. Its address is the link.
        if nsText.character(at: range.location) == UInt16(UInt8(ascii: "<")), range.length > 2 {
            links.append(.init(range: NSRange(location: range.location + 1, length: range.length - 2), target: .markdown(link.destination ?? "")))
            return
        }
        guard nsText.character(at: range.location) == UInt16(UInt8(ascii: "[")) else { return }
        let labelEnd = link.children
            .compactMap { $0.range.flatMap(map.range(of:)) }
            .map { NSMaxRange(NSRange($0, in: text)) }
            .max()
        guard let labelEnd, labelEnd > range.location + 1, labelEnd < NSMaxRange(range) else { return }

        hidden.append(.init(range: NSRange(location: range.location, length: 1), revealRange: range, revealsAtStart: false))
        hidden.append(.init(range: NSRange(location: labelEnd, length: NSMaxRange(range) - labelEnd), revealRange: range, revealsAtStart: false))

        // A comment in the label stays a comment, dimmed and with no link to click.
        var start = range.location + 1
        for comment in comments.ranges where comment.upperBound > start && comment.lowerBound < labelEnd {
            if comment.lowerBound > start {
                links.append(.init(range: NSRange(location: start, length: comment.lowerBound - start), target: .markdown(link.destination ?? "")))
            }
            start = comment.upperBound
        }
        if start < labelEnd {
            links.append(.init(range: NSRange(location: start, length: labelEnd - start), target: .markdown(link.destination ?? "")))
        }
    }

    /// Wikilinks and bare URLs from `InlineScanner.matches(in: text)`.
    mutating func addInlineLinks(_ matches: [InlineMatch]) {
        for match in matches {
            let range = NSRange(match.range, in: text)
            if case .url = match.kind {
                addBareURL(match, range)
                continue
            }
            guard !excluded.contains(where: { NSIntersectionRange($0, range).length > 0 }) else { continue }
            guard case .wikiLink(let link) = match.kind else { continue }
            if link.isEmbed {
                addEmbed(Embed(link), range, listDepth: listItems.depth(at: range.location))
            } else {
                addWikiLink(link, range)
            }
        }
    }

    /// A bare URL shows as written, so it hides nothing.
    private mutating func addBareURL(_ match: InlineMatch, _ range: NSRange) {
        let overlaps = { (other: NSRange) in NSIntersectionRange(other, range).length > 0 }
        let blocked = (excluded.filter(overlaps) + linkRanges.filter(overlaps)).compactMap { Range($0, in: text) }
        let inTableRow = tables.contains { NSLocationInRange(range.location, $0) }
        guard let linked = BareURL.linkedRange(of: match, in: text, blocked: blocked, inTableRow: inTableRow) else { return }
        let url = BareURL(String(text.unicodeScalars[linked]))
        links.append(.init(range: NSRange(linked, in: text), target: .markdown(url.destination)))
    }

    /// A link, not an embed: those go through `addEmbed`.
    private mutating func addWikiLink(_ link: WikiLink, _ range: NSRange) {
        let inner = NSRange(location: range.location + 2, length: range.length - 4)
        let pipe = nsText.range(of: "|", range: inner)
        let visible = pipe.location == NSNotFound ? inner : NSRange(location: NSMaxRange(pipe), length: NSMaxRange(inner) - NSMaxRange(pipe))

        hidden.append(.init(range: NSRange(location: range.location, length: visible.location - range.location), revealRange: range, revealsAtStart: false))
        hidden.append(.init(range: NSRange(location: NSMaxRange(visible), length: NSMaxRange(range) - NSMaxRange(visible)), revealRange: range, revealsAtStart: false))
        if pipe.location == NSNotFound {
            addSubpath(in: visible, revealRange: range)
        }
        links.append(.init(range: visible, target: .wiki(link)))
    }

    /// Shows `Note#Plan#Week 1` as `WikiLink.displayText` writes it, `Note › Plan › Week 1`. The `#` between two parts
    /// holds the separator. Empty parts, extra `#` and the spaces around each part hide, as in `[[#Plan]]` or `[[Note#]]`.
    private mutating func addSubpath(in visible: NSRange, revealRange: NSRange) {
        guard nsText.range(of: "#", range: visible).location != NSNotFound else { return }
        var parts: [NSRange] = []
        var start = visible.location
        while start <= NSMaxRange(visible) {
            let hash = nsText.range(of: "#", range: NSRange(location: start, length: NSMaxRange(visible) - start))
            let end = hash.location == NSNotFound ? NSMaxRange(visible) : hash.location
            let part = trimmingWhitespace(NSRange(location: start, length: end - start))
            if part.length > 0 {
                parts.append(part)
            }
            start = end + 1
        }
        // `[[#]]` names nothing, so it stays as written.
        guard !parts.isEmpty else { return }

        func hide(from start: Int, to end: Int) {
            guard end > start else { return }
            hidden.append(.init(range: NSRange(location: start, length: end - start), revealRange: revealRange, revealsAtStart: false))
        }
        var cursor = visible.location
        for (index, part) in parts.enumerated() {
            if index > 0 {
                let separator = nsText.range(of: "#", range: NSRange(location: cursor, length: part.location - cursor))
                hide(from: cursor, to: separator.location)
                hidden.append(.init(range: separator, revealRange: revealRange, revealsAtStart: false, holdsSubpathSeparator: true))
                cursor = NSMaxRange(separator)
            }
            hide(from: cursor, to: part.location)
            cursor = NSMaxRange(part)
        }
        hide(from: cursor, to: NSMaxRange(visible))
    }

    private func trimmingWhitespace(_ range: NSRange) -> NSRange {
        func isWhitespace(_ index: Int) -> Bool {
            Unicode.Scalar(nsText.character(at: index)).map(CharacterSet.whitespaces.contains) ?? false
        }
        var start = range.location
        var end = NSMaxRange(range)
        while start < end, isWhitespace(start) { start += 1 }
        while end > start, isWhitespace(end - 1) { end -= 1 }
        return NSRange(location: start, length: end - start)
    }

    // MARK: Helpers

    private func lineRange(at location: Int) -> NSRange {
        nsText.lineRange(for: NSRange(location: min(location, nsText.length), length: 0))
    }

    /// `line` without its line break.
    private func lineContent(_ line: NSRange) -> NSRange {
        var end = NSMaxRange(line)
        while end > line.location, [0x0A, 0x0D, 0x2028, 0x2029].contains(nsText.character(at: end - 1)) {
            end -= 1
        }
        return NSRange(location: line.location, length: end - line.location)
    }

    private func linesRange(_ range: NSRange) -> NSRange {
        nsText.lineRange(for: range)
    }

    private func isFence(_ line: NSRange) -> Bool {
        match(Patterns.fence, at: line.location, limit: NSMaxRange(line)) != nil
    }

    private func leadingCount(of character: Character, in range: NSRange) -> Int {
        nsText.substring(with: range).prefix { $0 == character }.count
    }

    /// An anchored regex match starting exactly at `location`.
    private func match(_ regex: NSRegularExpression, at location: Int, limit: Int) -> NSTextCheckingResult? {
        guard location <= limit else { return nil }
        return regex.firstMatch(in: text, options: [.anchored], range: NSRange(location: location, length: limit - location))
    }
}

/// Compiled once, since the analysis runs on every keystroke.
private enum Patterns {
    static let headingMarker = regex("#{1,6}[ \t]*")
    static let quoteMarker = regex("[ \t]{0,3}(?:>[ \t]?)+")
    /// The type is group 1 and the fold sign group 2.
    static let calloutMarker = regex("\\[!([A-Za-z][\\w-]*)\\]([+-]?)[ \t]*")
    /// The character in a task's box is group 1.
    static let orderedMarker = regex("\\d{1,9}[.)][ \t]+(?:\\[(\\X)\\](?:[ \t]+|$))?")
    static let bulletMarker = regex("[-*+][ \t]+(?:\\[(\\X)\\](?:[ \t]+|$))?")
    static let fence = regex("[ \t]{0,3}(?:`{3,}|~{3,})")
    /// After any quote marks and indentation.
    static let setextUnderline = regex("[ \t>]*(?:=+|-+)[ \t]*(?:\r\n|\r|\n)?$")

    private static func regex(_ pattern: String) -> NSRegularExpression {
        // The patterns are constants, so a failure here is a typo caught by the first test run.
        try! NSRegularExpression(pattern: pattern)
    }
}
