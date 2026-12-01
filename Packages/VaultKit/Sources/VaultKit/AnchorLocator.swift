import Foundation
import Markdown

/// Finds the place in a note that a link's subpath names, so following `[[Note#Plan#Week 1]]` or
/// `[[Note#^summary]]` can open the note there.
public enum AnchorLocator {
    public struct Anchor: Equatable, Sendable {
        /// Whole lines, from the start of the first to the end of the last, without its line break: a heading's
        /// line, or the paragraph, list item or block that a block id names.
        public let range: Range<String.Index>
        /// The zero-based line `range` starts on, counting the frontmatter.
        public let line: Int
    }

    /// Nil when the note has no such heading or block, or only has it inside code or a comment.
    public static func locate(_ subpath: LinkSubpath, in text: String) -> Anchor? {
        let note = ParsedNote(text)
        let found: Range<String.Index>? = switch subpath {
        case .headings(let path): heading(at: path, in: note)
        case .block(let id): block(id, in: note)
        }
        return found.map { anchor(spanning: $0, in: note.map) }
    }

    /// The index in `ReadingModel.blocks(for:)` of the top-level block that holds what `subpath` names, for reading
    /// view to scroll to. A heading inside a callout or list gives that callout or list. Nil when the note has no
    /// such heading or block.
    public static func readingBlockIndex(of subpath: LinkSubpath, in text: String) -> Int? {
        locate(subpath, in: text).flatMap { ReadingModel.blockIndex(containingLine: $0.line, in: text) }
    }

    /// The heading that starts on `line`, zero-based and counting the frontmatter, as the outline names one. Unlike
    /// a heading path, a line tells apart two headings with the same text under the same heading. Nil when no
    /// heading starts there.
    public static func locate(headingOnLine line: Int, in text: String) -> Anchor? {
        let note = ParsedNote(text)
        guard line < note.map.lineCount,
              headings(in: note).contains(where: { note.map.line(of: $0.range.lowerBound) == line }) else { return nil }
        let last = lastLine(ofHeadingOn: line, in: note.map)
        return Anchor(range: note.map.contentRange(ofLine: line).lowerBound..<note.map.contentRange(ofLine: last).upperBound, line: line)
    }

    // MARK: Headings

    /// Each heading of `path` has to sit in the section of the one before it, as `Week 1` under `Plan`. When no
    /// heading does, as after the outer heading was renamed, the first heading named like the last one counts,
    /// the way reading view matches a heading.
    private static func heading(at path: [String], in note: ParsedNote) -> Range<String.Index>? {
        let headings = headings(in: note)
        return index(of: path, in: headings).map { headings[$0].range }
    }

    private static func index(of path: [String], in headings: [Heading]) -> Int? {
        let path = path.map(Self.key)
        // The levels of the headings of `path` found so far, outermost first.
        var levels: [Int] = []
        for (index, heading) in headings.enumerated() {
            while let level = levels.last, heading.level <= level {
                levels.removeLast()
            }
            guard heading.keys.contains(path[levels.count]) else { continue }
            levels.append(heading.level)
            if levels.count == path.count { return index }
        }
        guard path.count > 1, let last = path.last else { return nil }
        return headings.firstIndex { $0.keys.contains(last) }
    }

    /// The text under the heading `path` names: from the line after the heading to the next heading at its level
    /// or above, or the end of the note. Subheadings belong to it. Nil when the note has no such heading.
    public static func section(under path: [String], in text: String) -> Range<String.Index>? {
        guard !path.isEmpty else { return nil }
        let note = ParsedNote(text)
        let headings = headings(in: note)
        guard let index = index(of: path, in: headings) else { return nil }
        let heading = headings[index]
        let last = lastLine(ofHeadingOn: note.map.line(of: heading.range.lowerBound), in: note.map)
        let lineEnd = note.map.contentRange(ofLine: last).upperBound
        let start = lineEnd < text.endIndex ? text.index(after: lineEnd) : text.endIndex
        let next = headings[(index + 1)...].first { $0.level <= heading.level }
        let end = next.map { note.map.lineStart(of: $0.range.lowerBound) } ?? text.endIndex
        return start..<max(start, end)
    }

    /// The last line of the heading that starts on `first`: that line for `## Plan`, or the `===` or `---` line
    /// under a setext heading. The parser's range for a setext heading followed by text runs into the next line.
    static func lastLine(ofHeadingOn first: Int, in map: SourceMap) -> Int {
        let text = map.text
        guard text[map.contentRange(ofLine: first)].drop(while: { $0 == " " }).first != "#" else { return first }
        return (first..<map.lineCount).first { text[map.contentRange(ofLine: $0)].wholeMatch(of: setextUnderline) != nil } ?? first
    }

    nonisolated(unsafe) private static let setextUnderline = /\ {0,3}(=+|-+)[ \t]*/

    private struct Heading {
        let level: Int
        /// The heading as reading view shows it and as the note writes it, as `key` reads them. A link can
        /// name either: `## Fase **2**` answers to `Fase 2` and to `Fase **2**`.
        let keys: Set<String>
        let range: Range<String.Index>
    }

    private static func headings(in note: ParsedNote) -> [Heading] {
        let comments = CommentRanges(ranges: note.commentsOutsideFormulas())
        var headings: [Heading] = []
        func visit(_ markup: Markup) {
            if let heading = markup as? Markdown.Heading {
                if let range = heading.range.flatMap(note.map.range(of:)), !comments.holds(range.lowerBound) {
                    let written = writtenText(of: note.text[range])
                    headings.append(Heading(level: heading.level, keys: [key(heading.plainText), key(written)], range: range))
                }
                return
            }
            for child in markup.children where child is BlockMarkup {
                visit(child)
            }
        }
        visit(note.document)
        return headings
    }

    /// The text of a heading's source: `Plan` for `## Plan ##`, and the first line of a setext heading.
    static func writtenText(of source: Substring) -> String {
        String(source.prefix { !$0.isLineBreak })
            .replacing(/^\s*#{1,6}(\s+|$)/, with: "")
            .replacing(/(\s+#+)?\s*$/, with: "")
    }

    /// How headings and link subpaths compare, as in Obsidian's `resolveSubpath`: case doesn't count, and
    /// punctuation counts as spaces, so `[[Note#Q&A Plans]]` finds `## Q&A: Plans` and `[[Note#O que é]]` finds
    /// `## O que é?`.
    static func key(_ text: String) -> String {
        String(text.precomposedStringWithCanonicalMapping.lowercased().map { punctuation.contains($0) ? " " : $0 })
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }

    /// The characters Obsidian's `stripHeading` turns into spaces. Not `'`, `-` or `_`.
    private static let punctuation = Set(##"!"#$%&()*+,.:;<=>?@^`{|}~/[]\"##)

    // MARK: Blocks

    /// A block id names the paragraph or list item that ends with it. On a line of its own after a list, quote,
    /// callout or table, it names that block instead.
    private static func block(_ id: String, in note: ParsedNote) -> Range<String.Index>? {
        let id = id.lowercased()
        let code = codeRanges(in: note)
        let comments = CommentRanges(ranges: note.commentsOutsideFormulas())
        let match = note.text.matches(of: BodyScan.blockIDPattern).first { match in
            match.output.id.lowercased() == id && !code.contains { $0.overlaps(match.range) } && !comments.holds(match.output.id.startIndex)
        }
        // The `^`, not the space the match starts with, which on an indented line of its own lies outside any block.
        guard let found = match?.output.id else { return nil }
        let location = note.text.index(before: found.startIndex)

        // Down to the innermost block that holds the id.
        var parent: Markup = note.document
        while true {
            let children = parent.children.compactMap { child -> (block: Markup, range: Range<String.Index>)? in
                guard child is BlockMarkup, let range = child.range.flatMap(note.map.range(of:)) else { return nil }
                return (child, range)
            }
            guard let index = children.firstIndex(where: { $0.range.contains(location) }) else {
                return parent.range.flatMap(note.map.range(of:))
            }
            let (block, range) = children[index]
            if block is Paragraph, index > 0,
               note.text[range].trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "^" + id {
                return children[index - 1].range
            }
            if block is Paragraph {
                return NoteBlocks.paragraphParts(of: range, in: note.text, comments: comments).first { $0.contains(location) } ?? range
            }
            if block is Markdown.Heading || block is Table {
                return range
            }
            parent = block
        }
    }

    /// The frontmatter, code blocks and HTML blocks, where `^id` is text.
    private static func codeRanges(in note: ParsedNote) -> [Range<String.Index>] {
        var ranges = note.frontmatter.map { [$0.blockRange] } ?? []
        func visit(_ markup: Markup) {
            if markup is CodeBlock || markup is HTMLBlock {
                if let range = markup.range.flatMap(note.map.range(of:)) { ranges.append(range) }
                return
            }
            for child in markup.children where child is BlockMarkup {
                visit(child)
            }
        }
        visit(note.document)
        return ranges
    }

    // MARK: Lines

    private static func anchor(spanning range: Range<String.Index>, in map: SourceMap) -> Anchor {
        let first = map.line(of: range.lowerBound)
        var last = map.line(of: range.upperBound)
        // A range that ends with its line break would otherwise take in the next line.
        if last > first, map.lineStart(of: range.upperBound) == range.upperBound {
            last -= 1
        }
        let start = map.contentRange(ofLine: first).lowerBound
        let end = map.contentRange(ofLine: last).upperBound
        return Anchor(range: start..<end, line: first)
    }
}
