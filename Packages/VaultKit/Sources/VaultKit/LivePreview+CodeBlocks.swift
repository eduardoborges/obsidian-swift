import Foundation

extension LivePreview {
    /// Fenced code blocks the visual editor draws in place of their text, by language. The app needs a widget for
    /// each one, since the analysis hides the block's text.
    public static let renderedCodeLanguages: Set<String> = ["base", "mermaid", "query"]

    /// The code blocks the editor draws, like ```base, in the order of the note.
    public var renderedCodeBlocks: [CodeBlockSpan] {
        blocks.compactMap { block in
            guard case .codeBlock(let language?) = block.kind, block.markerRange.length > 0 else { return nil }
            return CodeBlockSpan(range: block.range, opening: block.markerRange, language: language)
        }
    }

    /// A fenced code block that the editor draws, as a block widget over its lines.
    public struct CodeBlockSpan: Equatable, Sendable {
        /// The block's lines, fences included, with the last line break.
        public let range: NSRange
        /// The opening fence's line, where the drawing goes.
        public let opening: NSRange
        public let language: String

        /// The text between the fences, with the opening fence's indentation taken off each line, as CommonMark reads it.
        public func code(in text: NSString) -> String {
            let body = NSRange(location: NSMaxRange(opening), length: max(NSMaxRange(range) - NSMaxRange(opening), 0))
            var lines: [String] = []
            text.enumerateSubstrings(in: body, options: [.byLines]) { line, _, _, _ in lines.append(line ?? "") }
            if let last = lines.last, Self.isClosingFence(last) {
                lines.removeLast()
            }
            let indent = text.substring(with: opening).prefix { $0 == " " }.count
            return lines.map { line in
                let spaces = min(indent, line.prefix { $0 == " " }.count)
                return String(line.dropFirst(spaces)) + "\n"
            }.joined()
        }

        /// Where the caret goes to show the block's text for editing: at the start of its code.
        public var editingCaret: Int {
            NSMaxRange(opening) < NSMaxRange(range) ? NSMaxRange(opening) : opening.location
        }

        /// Steps out of the block's widget to the start of the line below it, or to the end of the line above it,
        /// where the caret leaves the widget showing. The frontmatter counts as the start of the note.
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

        /// Where text typed or pasted while the widget is selected goes: on a new line under the block.
        public func insertion(in text: NSString) -> TextEdit {
            var contentsEnd = 0
            text.getLineStart(nil, end: nil, contentsEnd: &contentsEnd, for: NSRange(location: max(NSMaxRange(range) - 1, range.location), length: 0))
            let lineBreak = contentsEnd < NSMaxRange(range)
                ? text.substring(with: NSRange(location: contentsEnd, length: NSMaxRange(range) - contentsEnd))
                : "\n"
            return TextEdit(range: NSRange(location: contentsEnd, length: 0), replacement: lineBreak, caret: contentsEnd + (lineBreak as NSString).length)
        }

        /// The same block `delta` characters further on, after an edit before it.
        public func offset(by delta: Int) -> CodeBlockSpan {
            CodeBlockSpan(
                range: NSRange(location: range.location + delta, length: range.length),
                opening: NSRange(location: opening.location + delta, length: opening.length),
                language: language
            )
        }

        static func isClosingFence(_ line: String) -> Bool {
            let fence = line.drop { $0 == " " }
            guard line.count - fence.count <= 3, let mark = fence.first, mark == "`" || mark == "~" else { return false }
            let marks = fence.prefix { $0 == mark }
            return marks.count >= 3 && fence.dropFirst(marks.count).allSatisfy(\.isWhitespace)
        }

        private static func isLineBreak(_ character: unichar) -> Bool {
            character == 0x0A || character == 0x0D || character == 0x2028 || character == 0x2029
        }
    }
}

extension LivePreview.Block {
    /// The lines between the fences of a fenced code block, which the editor colors by the block's language. `nil` for
    /// another block, an indented code block, one in a quote, whose lines start with `>`, or one the editor draws,
    /// like ```base, which has none of its text showing.
    public func fencedCode(in text: NSString) -> NSRange? {
        guard case .codeBlock = kind, markerRange.length == 0, NSMaxRange(range) <= text.length else { return nil }
        let opening = text.lineRange(for: NSRange(location: range.location, length: 0))
        // A block in a list item starts on the item's line.
        let line = text.substring(with: opening)
        let fence = line.firstMatch(of: /^[ \t]*(?:(?:[-*+]|\d{1,9}[.)])[ \t]+)?/).map { line[$0.range.upperBound...] } ?? line[...]
        guard fence.hasPrefix("```") || fence.hasPrefix("~~~") else { return nil }
        var end = NSMaxRange(range)
        if end > NSMaxRange(opening) {
            let last = text.lineRange(for: NSRange(location: end - 1, length: 0))
            var contentsEnd = 0
            text.getLineStart(nil, end: nil, contentsEnd: &contentsEnd, for: last)
            if last.location > opening.location,
               LivePreview.CodeBlockSpan.isClosingFence(text.substring(with: NSRange(location: last.location, length: contentsEnd - last.location))) {
                end = last.location
            }
        }
        let start = NSMaxRange(opening)
        return end > start ? NSRange(location: start, length: end - start) : nil
    }
}

extension Analyzer {
    /// A code block the editor draws hides whole until the caret goes into it, as a block embed does. Its opening
    /// line stays, at the height of the drawing, and the lines under it fold away.
    ///
    /// A caret right after the block is still in it when the block's last line has no line break, as at the end of
    /// the note, or when nothing closes the block, so what's typed there joins its code. A block nothing closes,
    /// outside lists and quotes, runs to the end of the note, and the blank lines there are its code too, though
    /// cmark leaves them out of its range. Such a block is always the note's last, so the tracker, which reads blocks
    /// one at a time, gets the same answer.
    mutating func hideRenderedCodeBlock(_ block: NSRange, opening: NSRange, isTopLevel: Bool) {
        let isClosed = isClosed(block, opening: opening)
        let revealsAtEnd = !isClosed || !endsWithLineBreak(block)
        let reveal = !isClosed && isTopLevel ? NSRange(location: block.location, length: nsText.length - block.location) : block
        hidden.append(.init(range: opening, revealRange: reveal, revealsAtStart: true, revealsAtEnd: revealsAtEnd))
        let rest = NSRange(location: NSMaxRange(opening), length: NSMaxRange(block) - NSMaxRange(opening))
        if rest.length > 0 {
            hidden.append(.init(range: rest, revealRange: reveal, revealsAtStart: true, revealsAtEnd: revealsAtEnd, foldsLines: true))
        }
    }

    private func endsWithLineBreak(_ block: NSRange) -> Bool {
        var contentsEnd = 0
        nsText.getLineStart(nil, end: nil, contentsEnd: &contentsEnd, for: NSRange(location: NSMaxRange(block) - 1, length: 0))
        return contentsEnd < NSMaxRange(block)
    }

    /// Whether a closing fence ends the block, as `CodeBlockSpan.code(in:)` reads it.
    private func isClosed(_ block: NSRange, opening: NSRange) -> Bool {
        let lastLine = nsText.lineRange(for: NSRange(location: NSMaxRange(block) - 1, length: 0))
        var contentsEnd = 0
        nsText.getLineStart(nil, end: nil, contentsEnd: &contentsEnd, for: lastLine)
        return lastLine.location > opening.location
            && LivePreview.CodeBlockSpan.isClosingFence(nsText.substring(with: NSRange(location: lastLine.location, length: contentsEnd - lastLine.location)))
    }
}
