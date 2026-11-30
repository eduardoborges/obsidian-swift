import Foundation

extension LivePreview {
    /// The tables the editor draws as a grid, in the order of the note.
    public var renderedTables: [TableSpan] {
        blocks.compactMap { block in
            guard block.kind == .table, block.markerRange.length > 0 else { return nil }
            return TableSpan(range: block.range, header: block.markerRange)
        }
    }

    /// A table that the editor draws as a grid, as a block widget over its lines.
    public struct TableSpan: Equatable, Sendable {
        /// The table's lines, from the header row on, with the last line break.
        public let range: NSRange
        /// The header row's line, where the drawing goes.
        public let header: NSRange

        /// The table as the note writes it now.
        public func table(in text: NSString) -> MarkdownTable? {
            guard NSMaxRange(range) <= text.length else { return nil }
            return MarkdownTable.parse(text, in: range)
        }

        /// Where the caret goes to show the table's Markdown: at the start of its header row.
        public var editingCaret: Int { header.location }

        /// Steps out of the table's widget to the start of the line below it, or to the end of the line above it,
        /// where the caret leaves the grid showing. The frontmatter counts as the start of the note.
        public func exit(forward: Bool, in text: NSString) -> EmbedSpan.Exit {
            if forward {
                let next = NSMaxRange(range)
                // The note's last line has no line break to step over.
                guard next > 0, next <= text.length, Self.isLineBreak(text.character(at: next - 1)) else { return .none }
                return .caret(next)
            }
            guard range.location > 0 else { return .none }
            var contentsEnd = 0
            text.getLineStart(nil, end: nil, contentsEnd: &contentsEnd, for: NSRange(location: range.location - 1, length: 0))
            if let frontmatter = Frontmatter.find(in: text as String), contentsEnd < NSRange(frontmatter.blockRange, in: text as String).upperBound {
                return .none
            }
            return .caret(contentsEnd)
        }

        /// Where text typed or pasted while the widget is selected goes: on a new line under the table, after a
        /// blank line, since a line right under it would be one of its rows.
        public func insertion(in text: NSString) -> TextEdit {
            var contentsEnd = 0
            text.getLineStart(nil, end: nil, contentsEnd: &contentsEnd, for: NSRange(location: max(NSMaxRange(range) - 1, range.location), length: 0))
            let lineBreak = contentsEnd < NSMaxRange(range)
                ? text.substring(with: NSRange(location: contentsEnd, length: NSMaxRange(range) - contentsEnd))
                : "\n"
            let insertion = lineBreak + lineBreak
            return TextEdit(range: NSRange(location: contentsEnd, length: 0), replacement: insertion, caret: contentsEnd + (insertion as NSString).length)
        }

        /// The same table `delta` characters further on, after an edit before it.
        public func offset(by delta: Int) -> TableSpan {
            TableSpan(range: NSRange(location: range.location + delta, length: range.length),
                      header: NSRange(location: header.location + delta, length: header.length))
        }

        private static func isLineBreak(_ character: unichar) -> Bool {
            character == 0x0A || character == 0x0D || character == 0x2028 || character == 0x2029
        }
    }
}

extension Analyzer {
    /// A table the editor can read as a grid draws in place of its text, as Obsidian's Live Preview does, until
    /// the caret goes into it. Its header row's line stays, at the height of the drawing, and the lines under it
    /// fold away. What's in its cells shows in the grid, so it gets no links, embeds or hidden syntax of its own.
    /// cmark can start the table on the lines of the paragraph above its header, which stay text.
    ///
    /// Returns false for a table the grid can't read, which stays text.
    mutating func addRenderedTable(_ range: NSRange) -> Bool {
        guard let table = MarkdownTable.parse(nsText, in: nsText.lineRange(for: range)) else { return false }
        let lines = table.range
        let header = table.headerLine
        excluded.append(lines)
        blocks.append(.init(kind: .table, range: lines, markerRange: header, depth: 0))

        // The caret at the very end of a table that ends the note is still on its last row.
        var contentsEnd = 0
        nsText.getLineStart(nil, end: nil, contentsEnd: &contentsEnd, for: NSRange(location: NSMaxRange(lines) - 1, length: 0))
        let revealsAtEnd = contentsEnd == NSMaxRange(lines)
        hidden.append(.init(range: header, revealRange: lines, revealsAtStart: true, revealsAtEnd: revealsAtEnd))
        let rest = NSRange(location: NSMaxRange(header), length: NSMaxRange(lines) - NSMaxRange(header))
        if rest.length > 0 {
            hidden.append(.init(range: rest, revealRange: lines, revealsAtStart: true, revealsAtEnd: revealsAtEnd, foldsLines: true))
        }
        return true
    }
}
