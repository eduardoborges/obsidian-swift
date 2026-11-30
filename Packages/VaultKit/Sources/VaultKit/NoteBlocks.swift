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
    /// The block's lines in the note, in UTF-16 units, without the id when it sits on a line of its own.
    public let range: NSRange
    public let placement: Placement
}

/// Lists a note's blocks and adds an id to one, the way Obsidian does when a link to a block without an id is picked.
public enum NoteBlocks {
    /// The note's blocks, in order. Headings are left out, since links name them by their text, and so is the
    /// frontmatter.
    public static func blocks(in text: String) -> [NoteBlock] {
        let note = ParsedNote(text)
        var blocks: [NoteBlock] = []
        collect(note.document.children, in: note, into: &blocks)
        return blocks
    }

    /// - Parameter inListItem: Only paragraphs and nested lists count inside a list item. A quote, code block or
    ///   table there belongs to the item, and the `^id` line it would need has to be indented to stay in the list.
    private static func collect(_ children: some Sequence<Markup>, in note: ParsedNote, inListItem: Bool = false, into blocks: inout [NoteBlock]) {
        let children = Array(children)
        for (index, child) in children.enumerated() {
            guard let range = child.range.flatMap(note.map.range(of:)) else { continue }
            switch child {
            case is Paragraph:
                // `^id` alone on a line names the block above it.
                guard ReadingModel.loneBlockID(in: child) == nil else { continue }
                blocks.append(endOfLineBlock(note.text[range], range: range, in: note.text))
            case let list as ListItemContainer:
                for item in list.listItems {
                    collect(item.children, in: note, inListItem: true, into: &blocks)
                }
            case is BlockQuote, is Table, is CodeBlock:
                guard !inListItem else { continue }
                let next = index + 1 < children.count ? children[index + 1] : nil
                blocks.append(NoteBlock(
                    text: displayText(of: note.text[range], kind: child),
                    id: next.flatMap(ReadingModel.loneBlockID(in:)),
                    range: NSRange(range, in: note.text),
                    placement: .ownLine
                ))
            default:
                continue
            }
        }
    }

    /// A paragraph or a list item's text, with the ` ^id` that may end it.
    private static func endOfLineBlock(_ source: Substring, range: Range<String.Index>, in text: String) -> NoteBlock {
        let lastLine = source.split(whereSeparator: \.isNewline).last ?? source
        let match = lastLine.firstMatch(of: BodyScan.blockIDPattern)
        var shown = source
        if let match {
            shown = source[..<match.range.lowerBound]
        }
        return NoteBlock(
            text: collapsed(shown),
            id: match.map { String($0.output.id) },
            range: NSRange(range, in: text),
            placement: .endOfLine
        )
    }

    private static func displayText(of source: Substring, kind: Markup) -> String {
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
