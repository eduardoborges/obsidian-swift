import Foundation
import Markdown

/// A block a `[[Note#^id]]` link can point to, as the link suggester lists them: a paragraph, a list item, or a
/// whole quote, callout, table or code block.
public struct NoteBlock: Equatable, Sendable {
    /// Where a new id goes.
    public enum Placement: Equatable, Sendable {
        /// ` ^id` at the end of the block's last line, as for a paragraph or a list item.
        case endOfLine
        /// `^id` on a line of its own after the block, with a blank line around it, as Obsidian's help asks for a
        /// quote, callout, table or code block.
        case ownLine
    }

    /// The block as it reads in a suggestion: its Markdown on one line, without its id or quote marks.
    public let text: String
    /// Without `^`. Nil when the block has none yet.
    public let id: String?
    /// The block's lines in the note, in UTF-16 units, without the id when it sits on a line of its own, and without
    /// the block comments before and after a paragraph's text.
    public let range: NSRange
    public let placement: Placement
}

/// Lists a note's blocks and adds an id to one, the way Obsidian does when a link to a block without an id is picked.
public enum NoteBlocks {
    /// The note's blocks, in order. As in Obsidian, headings are left out (links name them by their text), and so
    /// are the frontmatter, comments and blocks with no text outside a comment.
    public static func blocks(in text: String) -> [NoteBlock] {
        let note = ParsedNote(text)
        var blocks: [NoteBlock] = []
        collect(note.document.children, in: note, comments: CommentRanges(ranges: note.commentsOutsideFormulas()), into: &blocks)
        return blocks.filter { !$0.text.isEmpty }
    }

    /// - Parameter inListItem: Only paragraphs and nested lists count inside a list item. A quote, code block or
    ///   table there belongs to the item, and the `^id` line it would need has to be indented to stay in the list.
    private static func collect(
        _ children: some Sequence<Markup>, in note: ParsedNote, comments: CommentRanges<String.Index>, inListItem: Bool = false,
        into blocks: inout [NoteBlock]
    ) {
        for child in children {
            guard let range = child.range.flatMap(note.map.range(of:)) else { continue }
            switch child {
            case is Paragraph:
                // `^id` alone on a line names the block above it.
                guard ReadingModel.loneBlockID(in: child) == nil else { continue }
                for part in paragraphParts(of: range, in: note.text, comments: comments) {
                    blocks.append(endOfLineBlock(
                        child, source: note.text[part], in: note, comments: comments, endsBeforeComment: part.upperBound != range.upperBound
                    ))
                }
            case let list as ListItemContainer:
                for item in list.listItems {
                    collect(item.children, in: note, comments: comments, inListItem: true, into: &blocks)
                }
            case is BlockQuote, is Table, is CodeBlock:
                guard !inListItem else { continue }
                blocks.append(ownLineBlock(child, source: note.text[range], in: note, comments: comments))
            default:
                continue
            }
        }
    }

    /// A paragraph or a list item's text, with the ` ^id` that ends it or the `^id` alone on a line after it.
    /// When a block comment follows the text, an `^id` line after the paragraph names the comment instead.
    private static func endOfLineBlock(
        _ paragraph: Markup, source: Substring, in note: ParsedNote, comments: CommentRanges<String.Index>, endsBeforeComment: Bool
    ) -> NoteBlock {
        let lastLine = source.split(whereSeparator: \.isNewline).last ?? source
        let match = lastLine.firstMatch(of: BodyScan.blockIDPattern)
        var shown = source
        if let match {
            shown = source[..<match.range.lowerBound]
        }
        return NoteBlock(
            text: collapsed(withoutComments(shown, comments)),
            id: match.map { String($0.output.id) } ?? (endsBeforeComment ? nil : idOnItsOwnLine(after: paragraph, in: note, comments: comments)),
            range: NSRange(source.startIndex..<source.endIndex, in: note.text),
            placement: .endOfLine
        )
    }

    /// The paragraphs Obsidian reads in the parser's `paragraph`. The parser carries a paragraph on across a block
    /// comment, but Obsidian ends it where the comment starts and begins another after it. Each part runs from its
    /// first character outside block comments to the end of its last line with text, so a new ` ^id` goes before the
    /// comment that follows. A part with no text is left out.
    static func paragraphParts(
        of paragraph: Range<String.Index>, in text: String, comments: CommentRanges<String.Index>
    ) -> [Range<String.Index>] {
        guard !comments.ranges.isEmpty else { return [paragraph] }
        var parts: [Range<String.Index>] = []
        var first: String.Index?
        var last: String.Index?
        func endPart() {
            if let first, let last {
                parts.append(first..<(text[last..<paragraph.upperBound].firstIndex(where: \.isNewline) ?? paragraph.upperBound))
            }
            first = nil
            last = nil
        }
        var index = paragraph.lowerBound
        while index < paragraph.upperBound {
            if let comment = comments.comment(holding: index), isBlockComment(comment, in: text) {
                endPart()
                index = min(comment.upperBound, paragraph.upperBound)
                continue
            }
            if !text[index].isWhitespace {
                first = first ?? index
                last = index
            }
            index = text.index(after: index)
        }
        endPart()
        return parts
    }

    /// A `%%note%%` that closes on its line stays part of the paragraph around it.
    private static func isBlockComment(_ comment: Range<String.Index>, in text: String) -> Bool {
        Comments.opensBlock(at: comment.lowerBound, in: text.unicodeScalars)
    }

    /// `source` without its comments, which Obsidian leaves out of a block's text.
    private static func withoutComments(_ source: Substring, _ comments: CommentRanges<String.Index>) -> String {
        var kept = ""
        var cursor = source.startIndex
        for comment in comments.ranges where comment.overlaps(source.startIndex..<source.endIndex) {
            kept += source[cursor..<max(cursor, comment.lowerBound)]
            cursor = min(max(cursor, comment.upperBound), source.endIndex)
        }
        return kept + source[cursor...]
    }

    /// A quote, callout, table or code block, with the `^id` alone on a line after it. Without a blank line before
    /// it, that line becomes the quote's last line or the table's last row, and the id still counts.
    private static func ownLineBlock(_ block: Markup, source: Substring, in note: ParsedNote, comments: CommentRanges<String.Index>) -> NoteBlock {
        // An indented code block's range runs on to the start of the next line, where a new id would join the
        // paragraph below.
        var source = source
        while source.last?.isNewline == true {
            source.removeLast()
        }
        var shown = source
        var id = idOnItsOwnLine(after: block, in: note, comments: comments)
        if id == nil, let last = idOnLastLine(of: block, source: source), !comments.holds(last.start) {
            id = last.id
            shown = source[..<last.start]
        }
        return NoteBlock(
            text: displayText(of: withoutComments(shown, comments), kind: block), id: id,
            range: NSRange(source.startIndex..<source.endIndex, in: note.text), placement: .ownLine
        )
    }

    private static func idOnItsOwnLine(after block: Markup, in note: ParsedNote, comments: CommentRanges<String.Index>) -> String? {
        guard let next = ReadingModel.nextSibling(of: block), let id = ReadingModel.loneBlockID(in: next),
              let range = next.range.flatMap(note.map.range(of:)), !comments.holds(range.lowerBound) else { return nil }
        return id
    }

    /// The id that ends a quote's last line, as in `> text ^id`, or a table's last row when it holds only `^id`, as
    /// `ReadingModel` reads them. `start` is where the id starts, so the block's text can leave it out.
    private static func idOnLastLine(of block: Markup, source: Substring) -> (id: String, start: Substring.Index)? {
        let lastLineStart = source.lastIndex(where: \.isNewline).map(source.index(after:)) ?? source.startIndex
        switch block {
        case is BlockQuote:
            // In code, `^id` is text.
            guard lastBlock(in: block) is Paragraph,
                  let match = source[lastLineStart...].firstMatch(of: BodyScan.blockIDPattern) else { return nil }
            return (String(match.output.id), match.range.lowerBound)
        case let table as Table:
            guard table.body.childCount > 0, let row = table.body.child(at: table.body.childCount - 1) as? Table.Row else { return nil }
            let cells = Array(row.cells).map { $0.plainText.trimmingCharacters(in: .whitespaces) }
            guard let first = cells.first, cells.dropFirst().allSatisfy(\.isEmpty),
                  let match = first.wholeMatch(of: BodyScan.blockIDPattern) else { return nil }
            return (String(match.output.id), lastLineStart)
        default:
            return nil
        }
    }

    /// The block that ends `markup`, inside any list or quote that ends it.
    private static func lastBlock(in markup: Markup) -> Markup {
        var last = markup
        while last.childCount > 0, let child = last.child(at: last.childCount - 1), child is BlockMarkup {
            last = child
        }
        return last
    }

    private static func displayText(of source: String, kind: Markup) -> String {
        var lines = source.split(whereSeparator: \.isNewline).map(String.init)
        switch kind {
        case is BlockQuote:
            lines = lines.map { $0.replacing(/^[ \t]*(?:>[ \t]?)+/, with: "").replacing(/^\[![\w-]+\][+-]?[ \t]*/, with: "") }
        case is CodeBlock:
            // The fence lines say little about what's inside.
            lines = lines.filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("```") && !$0.trimmingCharacters(in: .whitespaces).hasPrefix("~~~") }
        default:
            break
        }
        return collapsed(lines.joined(separator: " "))
    }

    /// One line with single spaces, short enough to show and to match quickly.
    private static func collapsed(_ text: some StringProtocol) -> String {
        String(text.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(maxLength))
    }

    static let maxLength = 300

    // MARK: Ids

    /// The edit that gives `block` the id `id`. Obsidian's help asks for a blank line before and after an id on a
    /// line of its own, so a quote or table can't take the id in as one of its lines and the text below stays apart.
    public static func edit(adding id: String, to block: NoteBlock, in text: String) -> TextEdit {
        let end = NSMaxRange(block.range)
        switch block.placement {
        case .endOfLine:
            return TextEdit(range: NSRange(location: end, length: 0), replacement: " ^" + id, caret: nil)
        case .ownLine:
            let nsText = text as NSString
            var lineEnd = 0
            nsText.getLineStart(nil, end: &lineEnd, contentsEnd: nil, for: NSRange(location: max(end - 1, 0), length: 0))
            let followingLine = lineEnd < nsText.length
                ? nsText.substring(with: nsText.lineRange(for: NSRange(location: lineEnd, length: 0)))
                : ""
            let needsBlankAfter = !followingLine.allSatisfy(\.isWhitespace)
            return TextEdit(range: NSRange(location: end, length: 0), replacement: "\n\n^" + id + (needsBlankAfter ? "\n" : ""), caret: nil)
        }
    }

    /// Finds `block` again in `text`, which may have changed since the block was listed: the block with the same
    /// text, the one closest to where it was when several have it.
    public static func locate(_ block: NoteBlock, in text: String) -> NoteBlock? {
        blocks(in: text)
            .filter { $0.text == block.text && $0.placement == block.placement }
            .min { abs($0.range.location - block.range.location) < abs($1.range.location - block.range.location) }
    }

    /// A new id of 6 lowercase hex digits, the way Obsidian makes them, that `taken` doesn't hold in any case.
    public static func newID(avoiding taken: Set<String>, using generator: inout some RandomNumberGenerator) -> String {
        let taken = Set(taken.map { $0.lowercased() })
        while true {
            let id = (0..<6).map { _ in String(Int.random(in: 0..<16, using: &generator), radix: 16) }.joined()
            if !taken.contains(id) { return id }
        }
    }

    public static func newID(avoiding taken: Set<String>) -> String {
        var generator = SystemRandomNumberGenerator()
        return newID(avoiding: taken, using: &generator)
    }

    /// Every block id `text` holds, so a new one can differ from them. Ids in code count too, which costs nothing.
    public static func ids(in text: String) -> Set<String> {
        Set(text.matches(of: BodyScan.blockIDPattern).map { String($0.output.id) })
    }
}

public enum NoteBlockError: Error, Equatable {
    /// The note no longer holds the block, as after an edit in Obsidian.
    case notFound
}

extension NoteBlocks {
    /// Gives `block` a new id in the note at `url` and returns it, or returns the id the block already has. The note
    /// is read again first, since the index's copy can lag behind, and written only if nothing changed it since.
    public static func addID(to block: NoteBlock, inNoteAt url: URL, using generator: inout some RandomNumberGenerator) throws -> String {
        let snapshot = try NoteStore.load(url)
        guard let found = locate(block, in: snapshot.text) else { throw NoteBlockError.notFound }
        if let id = found.id { return id }
        let id = newID(avoiding: ids(in: snapshot.text), using: &generator)
        let text = TextEdit.applying([edit(adding: id, to: found, in: snapshot.text)], to: snapshot.text)
        _ = try NoteStore.save(text, to: url, replacing: snapshot)
        return id
    }

    public static func addID(to block: NoteBlock, inNoteAt url: URL) throws -> String {
        var generator = SystemRandomNumberGenerator()
        return try addID(to: block, inNoteAt: url, using: &generator)
    }
}
