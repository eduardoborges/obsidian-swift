import Foundation

extension LivePreview {
    /// The tables the editor draws as a grid, in the order of the note.
    public var renderedTables: [TableSpan] {
        blocks.compactMap { block in
            guard block.kind == .table, block.markerRange.length > 0 else { return nil }
            return TableSpan(
                range: block.range,
                header: NSRange(location: block.range.location, length: NSMaxRange(block.markerRange) - block.range.location),
                anchor: block.markerRange.location,
                listDepth: block.depth > 0 ? block.depth - 1 : nil
            )
        }
    }

    /// A table that the editor draws as a grid, as a block widget over its lines.
    public struct TableSpan: Equatable, Sendable {
        /// The table's lines, from the header row on, with the last line break.
        public let range: NSRange
        /// The header row's line, where the drawing goes.
        public let header: NSRange
        /// The header row's first character after its quote marks and indentation, which only the table hides. The
        /// drawing hangs from it, so it gives way to the Markdown once the caret is in the table, even in a callout,
        /// whose marks stay hidden.
        public let anchor: Int
        /// The depth of the list item that holds the table in a callout. The drawing lines up with that item's text.
        public let listDepth: Int?

        /// The table as the note writes it now.
        public func table(in text: NSString) -> MarkdownTable? {
            guard NSMaxRange(range) <= text.length else { return nil }
            return MarkdownTable.parse(text, in: range)
        }

        /// Where the caret goes to show the table's Markdown: at the start of its header row, past any quote marks.
        public var editingCaret: Int { anchor }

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
        /// blank line, since a line right under it would be one of its rows. In a callout both lines start with its
        /// quote marks, and the new one with the indentation of the list item the table is in, so they stay in it.
        /// A line under the table gets a blank line above it, or the new paragraph would take it in, even from
        /// outside the callout.
        public func insertion(in text: NSString) -> TextEdit {
            var contentsEnd = 0
            text.getLineStart(nil, end: nil, contentsEnd: &contentsEnd, for: NSRange(location: max(NSMaxRange(range) - 1, range.location), length: 0))
            let lineBreak = contentsEnd < NSMaxRange(range)
                ? text.substring(with: NSRange(location: contentsEnd, length: NSMaxRange(range) - contentsEnd))
                : "\n"
            let table = table(in: text)
            let prefix = table?.lines.first?.prefix ?? ""
            let quote = prefix.filter { $0 == ">" }
            let insertion = lineBreak + quote + lineBreak + (quote.isEmpty ? "" : prefix)
            let after = Self.blankLine(above: NSMaxRange(range), quoteDepth: table?.quoteDepth ?? 0, lineBreak: lineBreak, in: text)
            return TextEdit(range: NSRange(location: contentsEnd, length: 0), replacement: insertion + after, caret: contentsEnd + (insertion as NSString).length)
        }

        /// The line breaks that keep text typed on the blank line right under the table out of it, before and after
        /// the text. cmark reads any text there as a row, and the paragraph under it too, where Obsidian's Live
        /// Preview carries a table with outer pipes on only to lines that start with one. So the text gets a blank
        /// line above it, and one below when a paragraph follows, as typing with the table selected does. `nil` for
        /// text that starts a row with a pipe, for a table without outer pipes, whose rows Obsidian reads by their
        /// pipes, and anywhere else.
        ///
        /// In a callout, the blank line under the table holds only the callout's marks. Obsidian reads any text
        /// there as a row, as cmark does, whatever pipes the table has. Esc in a cell leaves the caret on that line,
        /// so text typed there gets the same blank lines, each with the callout's marks. Text that goes before the
        /// marks is outside the callout and stays as it is.
        public func separation(forTyping typed: String, at location: Int, in text: NSString) -> (before: String, after: String)? {
            let end = NSMaxRange(range)
            guard location >= end, location <= text.length, end > 0, end <= text.length, Self.isLineBreak(text.character(at: end - 1)),
                  let first = typed.first(where: { $0 != " " && $0 != "\t" }), first != "|", !first.isNewline,
                  let table = table(in: text) else { return nil }
            let depth = table.quoteDepth
            guard depth > 0 || text.substring(with: header).first(where: { $0 != " " && $0 != "\t" }) == "|" else { return nil }
            var lineStart = 0
            var lineEnd = 0
            var contentsEnd = 0
            text.getLineStart(&lineStart, end: &lineEnd, contentsEnd: &contentsEnd, for: NSRange(location: location, length: 0))
            let line = Self.quoteLine(from: lineStart, to: contentsEnd, quoteDepth: depth, in: text)
            guard lineStart == end, line.depth == depth, line.isBlank, location >= lineStart + (line.marks as NSString).length else { return nil }

            var breakStart = 0
            text.getLineStart(nil, end: nil, contentsEnd: &breakStart, for: NSRange(location: end - 1, length: 0))
            let lineBreak = text.substring(with: NSRange(location: breakStart, length: end - breakStart))
            return (lineBreak + (depth > 0 ? table.lines[0].prefix : ""), Self.blankLine(above: lineEnd, quoteDepth: depth, lineBreak: lineBreak, in: text))
        }

        /// The line break and blank line that keep the line starting at `location` out of a paragraph that ends right
        /// above it. Empty when no line, or a blank one, starts there.
        private static func blankLine(above location: Int, quoteDepth: Int, lineBreak: String, in text: NSString) -> String {
            guard location < text.length else { return "" }
            var contentsEnd = 0
            text.getLineStart(nil, end: nil, contentsEnd: &contentsEnd, for: NSRange(location: location, length: 0))
            // The blank line keeps the marks of the line after it, so that line stays in the quote it was in.
            let next = quoteLine(from: location, to: contentsEnd, quoteDepth: quoteDepth, in: text)
            return next.isBlank ? "" : lineBreak + next.marks
        }

        /// The quote marks, up to `quoteDepth`, that open the line from `start` to `end`, without the spaces after the
        /// last one, and whether nothing but spaces follows them.
        private static func quoteLine(from start: Int, to end: Int, quoteDepth: Int, in text: NSString) -> (depth: Int, marks: String, isBlank: Bool) {
            let (depth, marksEnd) = MarkdownTable.quoteMarks(in: text, from: start, to: end, upTo: quoteDepth)
            let marks = text.substring(with: NSRange(location: start, length: marksEnd - start))
            let isBlank = text.substring(with: NSRange(location: marksEnd, length: end - marksEnd)).allSatisfy { $0 == " " || $0 == "\t" }
            return (depth, String(marks.reversed().drop { $0 == " " || $0 == "\t" }.reversed()), isBlank)
        }

        /// `typed` at `location` with `separation(forTyping:at:in:)`'s line breaks around it, as one edit with the caret
        /// after `typed`. With `insertsTyped` false, the line breaks alone, with the caret where `typed` would go, for
        /// an input method that's about to put it there.
        public func separatedTyping(_ typed: String, at location: Int, in text: NSString, insertsTyped: Bool = true) -> TextEdit? {
            guard let (before, after) = separation(forTyping: typed, at: location, in: text) else { return nil }
            let inserted = before + (insertsTyped ? typed : "")
            return TextEdit(range: NSRange(location: location, length: 0), replacement: inserted + after,
                            caret: location + (inserted as NSString).length)
        }

        /// The same table `delta` characters further on, after an edit before it.
        public func offset(by delta: Int) -> TableSpan {
            TableSpan(range: NSRange(location: range.location + delta, length: range.length),
                      header: NSRange(location: header.location + delta, length: header.length), anchor: anchor + delta, listDepth: listDepth)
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
    /// cmark can start the table on the lines of the paragraph above its header, which stay text. `listDepth`
    /// counts the list items around the table, and goes in its block's depth. The block's marker is the header row
    /// past its quote marks and indentation, where the drawing is anchored.
    ///
    /// Returns false for a table the grid can't read, which stays text.
    mutating func addRenderedTable(_ range: NSRange, listDepth: Int) -> Bool {
        guard let table = MarkdownTable.parse(nsText, in: nsText.lineRange(for: range)) else { return false }
        let lines = table.range
        let header = table.headerLine
        excluded.append(lines)
        let prefix = (table.lines[0].prefix as NSString).length
        let marker = NSRange(location: header.location + prefix, length: header.length - prefix)
        blocks.append(.init(kind: .table, range: lines, markerRange: marker, depth: listDepth))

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
