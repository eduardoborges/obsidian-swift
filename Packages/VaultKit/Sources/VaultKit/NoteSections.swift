import Foundation
import Markdown

/// What an embed of a note shows: the whole note for `![[Note]]`, a heading's section for `![[Note#Heading]]`, or
/// a block for `![[Note#^id]]`.
public struct NoteSection: Equatable, Sendable {
    /// Markdown that `ReadingModel.blocks(for:)` reads on its own. The whole note keeps its frontmatter, which reading
    /// view leaves out. A section or block is cut out of the note without the indentation and quote marks of the
    /// list item or quote that holds it, so a nested item doesn't turn into a code block.
    public let markdown: String
    /// Where the part is in the note, from the start of its first line, without the blank lines after it. The whole
    /// note's is its body, after the frontmatter.
    public let range: Range<String.Index>
}

/// Cuts out the part of a note that an embed shows. `AnchorLocator` finds the heading or block, the way following a
/// link to it does, and this decides how much of the note goes with it.
public enum NoteSections {
    /// Nil when the note has no such heading or block, or only has it inside code.
    public static func section(_ subpath: LinkSubpath?, in text: String) -> NoteSection? {
        switch subpath {
        case nil: whole(text)
        case .headings(let path): heading(path, in: text)
        case .block(let id): block(id, in: text)
        }
    }

    /// The whole note. Its Markdown keeps the frontmatter for reading view to leave out, which also keeps a body that
    /// starts with a `---` rule from being read as frontmatter.
    public static func whole(_ text: String) -> NoteSection {
        let body = Frontmatter.body(of: text)
        return NoteSection(markdown: text, range: body.startIndex..<body.endIndex)
    }

    /// From the heading's line to the next heading at its level or above, or the end of the note, so subheadings come
    /// along. `["Plan", "Week 1"]` is the heading Week 1 under Plan. Only headings at the note's top level count, as
    /// in Obsidian: one inside a quote, callout or list item neither ends a section nor has one.
    public static func heading(_ path: [String], in text: String) -> NoteSection? {
        guard let located = AnchorLocator.locate(.headings(path), in: text), let name = path.last.map(AnchorLocator.key) else {
            return nil
        }
        let note = ParsedNote(text)
        let headings = note.document.children.compactMap { child -> (heading: Markdown.Heading, range: Range<String.Index>)? in
            guard let heading = child as? Markdown.Heading, let range = heading.range.flatMap(note.map.range(of:)) else { return nil }
            return (heading, range)
        }
        // The locator also finds headings inside quotes and lists, and one of those can come before a top-level heading
        // with the same name.
        guard let index = headings.firstIndex(where: { note.map.line(of: $0.range.lowerBound) == located.line })
                ?? headings.firstIndex(where: { found in
                    [found.heading.plainText, AnchorLocator.writtenText(of: text[found.range])].map(AnchorLocator.key).contains(name)
                }) else { return nil }
        let level = headings[index].heading.level
        let next = headings[(index + 1)...].first { $0.heading.level <= level }
        let under = next.map { note.map.lineStart(of: $0.range.lowerBound) } ?? text.endIndex
        let start = note.map.lineStart(of: headings[index].range.lowerBound)
        let headingLineEnd = note.map.contentRange(ofLine: note.map.line(of: start)).upperBound
        let range = start..<max(headingLineEnd, endTrimmingBlankLines(under, in: text))
        return NoteSection(markdown: String(text[range]), range: range)
    }

    /// The paragraph or list item whose last line ends in ` ^id`, a list item with the items nested under it, the
    /// quote or callout whose last line does, or the list, quote, callout or table right before a line that holds only
    /// `^id`. The id stays in the Markdown, where
    /// reading view hides it.
    public static func block(_ id: String, in text: String) -> NoteSection? {
        guard let anchor = AnchorLocator.locate(.block(id), in: text) else { return nil }
        let note = ParsedNote(text)
        let first = anchor.line
        let lines = first...(first + text[anchor.range].count(where: \.isLineBreak))
        guard let block = outermostBlock(spanning: lines, in: note),
              let start = block.range.flatMap(note.map.range(of:))?.lowerBound,
              let last = Self.lines(of: block, in: note.map)?.upperBound else {
            return NoteSection(markdown: String(text[anchor.range]), range: anchor.range)
        }
        let lineStart = note.map.lineStart(of: start)
        let range = lineStart..<note.map.contentRange(ofLine: last).upperBound
        return NoteSection(markdown: dedented(text[range], by: text.distance(from: lineStart, to: start)), range: range)
    }

    /// The outermost block that takes exactly `lines`, as a quote rather than the paragraph inside it. An id that ends
    /// a quote's last line names the whole quote, as `NoteBlocks` reads it, and a list item's first paragraph stands
    /// for the item, so the items nested under it come along.
    private static func outermostBlock(spanning lines: ClosedRange<Int>, in note: ParsedNote) -> Markup? {
        var parent: Markup = note.document
        while true {
            let holder = parent.children.first { child in
                child is BlockMarkup && Self.lines(of: child, in: note.map)?.contains(lines.lowerBound) == true
            }
            guard let holder, let holderLines = Self.lines(of: holder, in: note.map),
                  holderLines.lowerBound <= lines.lowerBound, holderLines.upperBound >= lines.upperBound else { return nil }
            if holder is BlockQuote, holderLines.upperBound == lines.upperBound {
                return holder
            }
            if holderLines == lines {
                if holder is Paragraph, holder.indexInParent == 0, let item = holder.parent as? ListItem {
                    return item
                }
                return holder
            }
            parent = holder
        }
    }

    /// The zero-based lines a block takes. A range that ends with its line break doesn't take the next line.
    private static func lines(of markup: Markup, in map: SourceMap) -> ClosedRange<Int>? {
        guard let range = markup.range.flatMap(map.range(of:)) else { return nil }
        let first = map.line(of: range.lowerBound)
        var last = map.line(of: range.upperBound)
        if last > first, map.lineStart(of: range.upperBound) == range.upperBound {
            last -= 1
        }
        return first...last
    }

    /// The block's lines without what comes before the block on its first line, and without as much of the same
    /// indentation and quote marks on the lines after it. Line breaks stay as the note writes them.
    private static func dedented(_ lines: Substring, by indent: Int) -> String {
        guard indent > 0 else { return String(lines) }
        var result = ""
        var lineStart = lines.startIndex
        while true {
            let lineEnd = lines[lineStart...].firstIndex(where: \.isLineBreak) ?? lines.endIndex
            let line = lines[lineStart..<lineEnd]
            if lineStart == lines.startIndex {
                result += line.dropFirst(indent)
            } else {
                var dropped = 0
                result += line.drop { character in
                    guard dropped < indent, character == " " || character == "\t" || character == ">" else { return false }
                    dropped += 1
                    return true
                }
            }
            guard lineEnd < lines.endIndex else { return result }
            result.append(lines[lineEnd])
            lineStart = lines.index(after: lineEnd)
        }
    }

    /// `end` moved back over the blank lines and spaces before it.
    private static func endTrimmingBlankLines(_ end: String.Index, in text: String) -> String.Index {
        var end = end
        while end > text.startIndex, text[text.index(before: end)].isWhitespace {
            end = text.index(before: end)
        }
        return end
    }
}

/// The notes an embed shows inside, outermost first. A note that embeds itself, directly or through other notes,
/// stops after one round instead of showing forever, and so does a chain of embeds deeper than Obsidian goes.
public struct EmbedChain: Hashable, Sendable {
    /// How many notes can show inside each other. Obsidian's help doesn't say. Forum posts put its limit at 5.
    public static let maxDepth = 5

    public enum Step: Equatable, Sendable {
        /// The chain with the embed added, for the embeds inside it.
        case show(EmbedChain)
        /// The same part of the same note already shows further out.
        case loop
        /// The embed would go deeper than `maxDepth`.
        case tooDeep
    }

    private struct Link: Hashable, Sendable {
        let path: String
        /// The subpath as `AnchorLocator` compares headings, so `#Plan` and `#plan` are the same part. Nil for the
        /// whole note.
        let key: String?
    }

    private var links: [Link]

    /// Starts at the file whose own blocks show, which counts as the whole note.
    public init(root path: String) {
        links = [Link(path: path, key: nil)]
    }

    /// How many embeds deep the chain is: 0 for the note itself.
    public var depth: Int {
        links.count - 1
    }

    /// What happens to an embed of `subpath` in the note at `path` that sits at the end of the chain.
    public func entering(_ path: String, subpath: LinkSubpath?) -> Step {
        let link = Link(path: path, key: subpath.map(Self.key))
        if links.contains(link) { return .loop }
        guard depth < Self.maxDepth else { return .tooDeep }
        var chain = self
        chain.links.append(link)
        return .show(chain)
    }

    private static func key(_ subpath: LinkSubpath) -> String {
        switch subpath {
        case .headings(let path): path.map(AnchorLocator.key).joined(separator: "#")
        case .block(let id): "^" + id.lowercased()
        }
    }
}
