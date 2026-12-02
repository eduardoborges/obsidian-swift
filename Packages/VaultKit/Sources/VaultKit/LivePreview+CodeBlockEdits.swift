import Foundation

extension LivePreview.CodeBlockSpan {
    /// The edit that puts `code` in the block in place of what `code(in:)` reads now, as a base's toolbar does to a
    /// ```base block. Only the lines that differ change. Each is written with the opening fence's indentation and the
    /// note's line breaks, so a block under a list item stays under it. `nil` when the block already holds `code`.
    public func replacingCode(with code: String, in text: NSString) -> TextEdit? {
        let lines = bodyLines(in: text)
        let indent = text.substring(with: opening).prefix { $0 == " " }.count
        let old = lines.map { line in
            let content = text.substring(with: line.contents)
            return String(content.dropFirst(min(indent, content.prefix { $0 == " " }.count)))
        }
        var new = code.components(separatedBy: "\n")
        if new.last == "" { new.removeLast() }

        // Lines that match at the top and the bottom stay byte for byte.
        var start = 0
        while start < old.count, start < new.count, old[start] == new[start] { start += 1 }
        var end = 0
        while end < old.count - start, end < new.count - start, old[old.count - 1 - end] == new[new.count - 1 - end] { end += 1 }
        let removed = lines[start..<(lines.count - end)]
        let added = new[start..<(new.count - end)].map { $0.isEmpty ? "" : String(repeating: " ", count: indent) + $0 }
        guard !removed.isEmpty || !added.isEmpty else { return nil }

        let lineBreak = Self.lineBreak(endingLine: opening, in: text)
        let bodyEnd = lines.last.map { NSMaxRange($0.whole) } ?? NSMaxRange(opening)
        let location = removed.first?.whole.location ?? (start < lines.count ? lines[start].whole.location : bodyEnd)
        let length = removed.reduce(0) { $0 + $1.whole.length }
        // At the end of a note, an unclosed block can end without a line break, and the edit keeps it that way.
        let endsOpen = start + removed.count == lines.count && (lines.last.map { !$0.hasLineBreak } ?? !Self.endsWithLineBreak(opening, in: text))
        guard endsOpen else {
            return TextEdit(range: NSRange(location: location, length: length), replacement: added.map { $0 + lineBreak }.joined())
        }
        if removed.isEmpty {
            return TextEdit(range: NSRange(location: location, length: 0), replacement: added.map { lineBreak + $0 }.joined())
        }
        return TextEdit(range: NSRange(location: location, length: length), replacement: added.joined(separator: lineBreak))
    }

    /// A line between the fences, whole and without its line break.
    private struct BodyLine {
        let whole: NSRange
        let contents: NSRange

        var hasLineBreak: Bool { NSMaxRange(contents) < NSMaxRange(whole) }
    }

    /// The lines `code(in:)` reads, minus the closing fence.
    private func bodyLines(in text: NSString) -> [BodyLine] {
        var lines: [BodyLine] = []
        var location = NSMaxRange(opening)
        while location < NSMaxRange(range) {
            var end = 0
            var contentsEnd = 0
            text.getLineStart(nil, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: location, length: 0))
            lines.append(BodyLine(whole: NSRange(location: location, length: end - location), contents: NSRange(location: location, length: contentsEnd - location)))
            location = end
        }
        if let last = lines.last, Self.isClosingFence(text.substring(with: last.contents)) {
            lines.removeLast()
        }
        return lines
    }

    private static func lineBreak(endingLine line: NSRange, in text: NSString) -> String {
        var contentsEnd = 0
        var end = 0
        text.getLineStart(nil, end: &end, contentsEnd: &contentsEnd, for: line)
        return end > contentsEnd ? text.substring(with: NSRange(location: contentsEnd, length: end - contentsEnd)) : "\n"
    }

    private static func endsWithLineBreak(_ line: NSRange, in text: NSString) -> Bool {
        var contentsEnd = 0
        var end = 0
        text.getLineStart(nil, end: &end, contentsEnd: &contentsEnd, for: line)
        return end > contentsEnd
    }
}

extension LivePreview {
    /// The ```language block that holds `code` as `CodeBlockSpan.code(in:)` reads it, for a view that knows its block by
    /// its code and the line it started on. Trailing line breaks don't count, since reading view's code drops the last
    /// one. When several blocks hold the same code, the one that starts nearest to zero-based `line`. `nil` when no
    /// block holds `code` anymore.
    public static func renderedCodeBlock(holding code: String, language: String, nearLine line: Int, in text: String) -> CodeBlockSpan? {
        let nsText = text as NSString
        let code = code.trimmingTrailingLineBreaks
        let blocks = analyze(text).renderedCodeBlocks.filter { $0.language == language && $0.code(in: nsText).trimmingTrailingLineBreaks == code }
        return blocks.min { abs(lineNumber(at: $0.range.location, in: nsText) - line) < abs(lineNumber(at: $1.range.location, in: nsText) - line) }
    }

    /// The zero-based line `location` is on, counting LF, CR and CRLF as line breaks, as cmark does.
    static func lineNumber(at location: Int, in text: NSString) -> Int {
        var line = 0
        var index = 0
        while index < min(location, text.length) {
            let character = text.character(at: index)
            index += 1
            if character == 0x0A || (character == 0x0D && !(index < text.length && text.character(at: index) == 0x0A)) {
                line += 1
            }
        }
        return line
    }
}

extension String {
    /// The text without its trailing line breaks.
    public var trimmingTrailingLineBreaks: String {
        String(self[..<(lastIndex { !$0.isNewline }.map(index(after:)) ?? startIndex)])
    }
}
