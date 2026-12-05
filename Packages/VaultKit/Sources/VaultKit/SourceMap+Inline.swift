import Markdown

extension SourceMap {
    /// Where `markup` sits in the text.
    ///
    /// cmark-gfm counts the columns of the inline nodes on a paragraph's later lines from where its first line's
    /// text starts. A line whose text starts elsewhere, like a lazy line right under a list item or a quote
    /// (`- item\nlazy **bold**`), would put the bold, links and code on it a few characters off.
    ///
    /// The end of a code span or an HTML tag that breaks a line is counted from where the text on its last line
    /// starts, and an HTML tag's count leaves its closing `>` out.
    func range(of markup: Markup) -> Range<String.Index>? {
        if markup is Strikethrough, let range = strikethroughRange(markup) { return range }
        guard let source = markup.range else { return nil }
        guard markup is InlineMarkup, let block = Self.leafBlock(holding: markup),
              let blockStart = block.range?.lowerBound, source.upperBound.line > blockStart.line else {
            return range(of: source)
        }
        let lower = shifted(source.lowerBound, in: block, from: blockStart, by: 1 - blockStart.column)
        let breaksLine = source.upperBound.line > source.lowerBound.line && (markup is InlineCode || markup is InlineHTML)
        let upper = if breaksLine {
            shifted(source.upperBound, in: block, from: blockStart, by: markup is InlineHTML ? 1 : 0)
        } else {
            shifted(source.upperBound, in: block, from: blockStart, by: 1 - blockStart.column)
        }
        guard lower <= upper else { return range(of: source) }
        return range(of: lower..<upper)
    }

    /// cmark-gfm leaves a strikethrough's end on the line it starts on, so one that breaks a line ends in the wrong
    /// place or has no range at all. It runs from the tildes before its first child to the ones after its last.
    private func strikethroughRange(_ markup: Markup) -> Range<String.Index>? {
        guard markup.childCount > 0,
              let first = markup.child(at: 0).flatMap(range(of:)),
              let last = markup.child(at: markup.childCount - 1).flatMap(range(of:)) else { return nil }
        let tilde = UInt8(ascii: "~")
        let opening = text.utf8[..<first.lowerBound].reversed().prefix { $0 == tilde }.count
        let closing = text.utf8[last.upperBound...].prefix { $0 == tilde }.count
        let width = min(opening, closing)
        guard width > 0 else { return nil }
        return text.utf8.index(first.lowerBound, offsetBy: -width)..<text.utf8.index(last.upperBound, offsetBy: width)
    }

    private static func leafBlock(holding markup: Markup) -> Markup? {
        var node = markup.parent
        while let current = node, current is InlineMarkup {
            node = current.parent
        }
        return node
    }

    /// `location` moved to where the text on its line starts, plus `offset` columns.
    private func shifted(_ location: SourceLocation, in block: Markup, from blockStart: SourceLocation, by offset: Int) -> SourceLocation {
        guard location.line > blockStart.line, location.line <= lineCount,
              let start = textStart(onLine: location.line, in: block) else { return location }
        let column = location.column + start + offset
        guard column >= 1 else { return location }
        return SourceLocation(line: location.line, column: column, source: location.source)
    }

    /// The UTF-8 offset in the line where cmark-gfm takes the paragraph's text from, less the spaces it puts in
    /// for a tab a container only half used.
    private func textStart(onLine line: Int, in block: Markup) -> Int? {
        var cursor = LineCursor(Array(text[contentRange(ofLine: line - 1)].utf8))
        for container in Self.containers(around: block) {
            guard let matched = match(container, at: &cursor, line: line) else { return nil }
            // A line that stops matching its containers carries on the paragraph lazily, from where it stopped.
            if !matched {
                return cursor.offset + (cursor.partialTab ? 1 - cursor.columnsLeftInTab : 0)
            }
        }
        return cursor.firstNonSpace.offset
    }

    /// The block quotes and list items `block` sits in, outermost first.
    private static func containers(around block: Markup) -> [Markup] {
        var containers: [Markup] = []
        var node = block.parent
        while let current = node {
            if current is BlockQuote || current is ListItem { containers.insert(current, at: 0) }
            node = current.parent
        }
        return containers
    }

    /// Whether `container` goes on in this line, consuming its prefix. `nil` for a container this can't follow.
    private func match(_ container: Markup, at cursor: inout LineCursor, line: Int) -> Bool? {
        guard let start = container.range?.lowerBound else { return nil }
        if container is BlockQuote {
            return cursor.consumeQuoteMarker()
        }
        if start.line == line {
            return cursor.consumeListMarker() != nil
        }
        guard let indent = contentIndent(of: container, line: start.line) else { return nil }
        guard cursor.firstNonSpace.indent >= indent else { return false }
        cursor.advance(columns: indent)
        return true
    }

    /// How far a list item's later lines need indenting, in columns, past its parent's own prefix.
    private func contentIndent(of item: Markup, line: Int) -> Int? {
        var cursor = LineCursor(Array(text[contentRange(ofLine: line - 1)].utf8))
        for container in Self.containers(around: item) {
            guard match(container, at: &cursor, line: line) == true else { return nil }
        }
        return cursor.consumeListMarker()
    }
}

/// Walks a line's container prefixes the way cmark-gfm does, with tab stops every 4 columns.
private struct LineCursor {
    let bytes: [UInt8]
    var offset = 0
    var column = 0
    /// A tab that a container used only part of, as in `- a\n\tb`.
    var partialTab = false

    init(_ bytes: [UInt8]) {
        self.bytes = bytes
    }

    var columnsLeftInTab: Int {
        4 - column % 4
    }

    /// The first byte past the spaces and tabs at the cursor, and their width in columns.
    var firstNonSpace: (offset: Int, indent: Int) {
        var index = offset
        var width = 0
        var toTab = 4 - column % 4
        while index < bytes.count {
            if bytes[index] == UInt8(ascii: " ") {
                width += 1
                toTab = toTab == 1 ? 4 : toTab - 1
            } else if bytes[index] == UInt8(ascii: "\t") {
                width += toTab
                toTab = 4
            } else {
                break
            }
            index += 1
        }
        return (index, width)
    }

    mutating func advance(columns count: Int) {
        var count = count
        while count > 0, offset < bytes.count {
            if bytes[offset] == UInt8(ascii: "\t") {
                let toTab = columnsLeftInTab
                partialTab = toTab > count
                let step = min(count, toTab)
                column += step
                offset += partialTab ? 0 : 1
                count -= step
            } else {
                partialTab = false
                offset += 1
                column += 1
                count -= 1
            }
        }
    }

    mutating func advance(toByte end: Int) {
        while offset < bytes.count, offset < end {
            column += bytes[offset] == UInt8(ascii: "\t") ? columnsLeftInTab : 1
            offset += 1
        }
        partialTab = false
    }

    /// `>` and the space after it, up to 3 columns in.
    mutating func consumeQuoteMarker() -> Bool {
        let (index, indent) = firstNonSpace
        guard indent <= 3, index < bytes.count, bytes[index] == UInt8(ascii: ">") else { return false }
        advance(columns: indent + 1)
        if offset < bytes.count, bytes[offset] == UInt8(ascii: " ") || bytes[offset] == UInt8(ascii: "\t") {
            advance(columns: 1)
        }
        return true
    }

    /// A list marker and the spaces after it, returning the indent the item's later lines need.
    mutating func consumeListMarker() -> Int? {
        let (index, markerOffset) = firstNonSpace
        guard markerOffset <= 3, index < bytes.count else { return nil }
        var end = index
        if [UInt8(ascii: "-"), UInt8(ascii: "+"), UInt8(ascii: "*")].contains(bytes[index]) {
            end += 1
        } else {
            while end < bytes.count, end - index < 9, (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(bytes[end]) {
                end += 1
            }
            guard end > index, end < bytes.count, bytes[end] == UInt8(ascii: ".") || bytes[end] == UInt8(ascii: ")") else { return nil }
            end += 1
        }
        let width = end - index
        advance(toByte: end)
        let markerEnd = (offset, column, partialTab)
        var spaces = 0
        while spaces <= 5, offset < bytes.count, bytes[offset] == UInt8(ascii: " ") || bytes[offset] == UInt8(ascii: "\t") {
            let before = column
            advance(columns: 1)
            spaces += column - before
        }
        // One space when the item is empty on this line or its text is indented code.
        if spaces >= 5 || spaces < 1 || offset >= bytes.count {
            (offset, column, partialTab) = markerEnd
            if spaces > 0 { advance(columns: 1) }
            return markerOffset + width + 1
        }
        return markerOffset + width + spaces
    }
}
