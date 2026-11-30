import Foundation
import Yams

/// Block-style YAML read line by line: which lines hold each key and list item, at what column, and where
/// each value is written. A change becomes a few edits to whole lines or to one value's text, so comments,
/// quoting, blank lines and line breaks everywhere else stay byte for byte as they were.
///
/// It follows the YAML that `.base` files use: block mappings and lists, comments, and values written in
/// place (plain or quoted scalars, flow lists like `[a, b]`). Layouts it can't follow throw `Unsupported`,
/// and so do edits that land inside a flow mapping, on a node with an anchor, alias or tag, or on a value
/// that runs over several lines. Such values elsewhere in the file are skipped whole and left alone.
struct YAMLLines {
    struct Unsupported: Error {
        let reason: String
    }

    struct Line {
        let start: String.Index
        /// Where the line's text ends, before its line break.
        let end: String.Index
        /// Where the next line starts. The same as `end` on a last line without a line break.
        let next: String.Index
        let indent: Int
        let isBlank: Bool
        let isComment: Bool

        var isFiller: Bool { isBlank || isComment }
    }

    indirect enum Value {
        /// `key:` with nothing after it or under it.
        case empty
        case inline(Inline)
        case mapping(Mapping)
        case sequence(Sequence)
    }

    /// A value written out in place instead of as nested keys or items.
    struct Inline {
        enum Kind {
            case plain, singleQuoted, doubleQuoted, flowSequence, flowMapping
            /// A `|` or `>` block scalar.
            case block
            /// Starts with an anchor, an alias or a tag.
            case other
        }

        let kind: Kind
        /// The value's text, through its closing quote or bracket, without a comment after it.
        let range: Range<String.Index>
        let line: Int
        let lastLine: Int
    }

    struct Entry {
        let key: String
        let line: Int
        let column: Int
        /// Right after the colon.
        let colonEnd: String.Index
        let value: Value
        /// The last line of the value. Blank lines and comments after it go with whatever follows.
        let lastLine: Int
        /// False for the first key of a list item, which shares its line with the dash.
        let startsLine: Bool
    }

    struct Mapping {
        let column: Int
        let entries: [Entry]

        subscript(key: String) -> Entry? {
            entries.first { $0.key == key }
        }

        var lastLine: Int { entries[entries.count - 1].lastLine }
    }

    struct Sequence {
        /// The column of the dashes.
        let column: Int
        let items: [Item]

        var lastLine: Int { items[items.count - 1].lastLine }
    }

    struct Item {
        let line: Int
        let value: Value
        let lastLine: Int
    }

    let text: String
    let lines: [Line]
    let root: Mapping
    /// The first line after a `---` that starts the document, or 0.
    let bodyStart: Int
    /// The file's own line break, for new lines.
    let newline: String
    /// How far a nested mapping sits right of its key.
    let indentUnit: Int
    /// How far a list's dashes sit right of its key: 0 when they sit at the key's column.
    let listIndent: Int

    init(_ text: String) throws(Unsupported) {
        self.text = text
        lines = Self.lines(in: text)
        (root, bodyStart) = try Parser(text: text, lines: lines).document()
        newline = text.contains("\r\n") ? "\r\n" : "\n"
        indentUnit = Self.firstIndent(in: root) ?? 2
        listIndent = Self.firstListIndent(in: root) ?? indentUnit
    }

    private static func lines(in text: String) -> [Line] {
        var lines: [Line] = []
        // A byte order mark isn't part of the first line's text.
        var start = text.first == "\u{FEFF}" ? text.index(after: text.startIndex) : text.startIndex
        while start < text.endIndex {
            let end = text[start...].firstIndex(where: \.isNewline) ?? text.endIndex
            let next = end < text.endIndex ? text.index(after: end) : end
            let indent = text[start..<end].prefix { $0 == " " }.count
            let content = text[start..<end].dropFirst(indent)
            lines.append(Line(
                start: start, end: end, next: next, indent: indent,
                isBlank: content.allSatisfy(\.isWhitespace), isComment: content.first == "#"
            ))
            start = next
        }
        return lines
    }

    private static func firstIndent(in mapping: Mapping) -> Int? {
        for entry in mapping.entries {
            if case .mapping(let child) = entry.value, child.column > entry.column {
                return child.column - entry.column
            }
            if let indent = firstIndent(in: entry.value) { return indent }
        }
        return nil
    }

    private static func firstIndent(in value: Value) -> Int? {
        switch value {
        case .mapping(let mapping): firstIndent(in: mapping)
        case .sequence(let sequence): sequence.items.lazy.compactMap { firstIndent(in: $0.value) }.first
        case .empty, .inline: nil
        }
    }

    private static func firstListIndent(in mapping: Mapping) -> Int? {
        for entry in mapping.entries {
            switch entry.value {
            case .sequence(let sequence):
                return sequence.column - entry.column
            case .mapping(let child):
                if let indent = firstListIndent(in: child) { return indent }
            case .empty, .inline:
                continue
            }
        }
        return nil
    }
}

// MARK: - Reading

private struct Parser {
    typealias Unsupported = YAMLLines.Unsupported

    let text: String
    let lines: [YAMLLines.Line]

    /// The top-level mapping, and the first line after a `---` that starts the document, or 0.
    func document() throws(Unsupported) -> (root: YAMLLines.Mapping, bodyStart: Int) {
        let empty = YAMLLines.Mapping(column: 0, entries: [])
        guard var first = nextContent(after: -1) else { return (empty, 0) }
        var bodyStart = 0
        if isDocumentStart(first) {
            bodyStart = first + 1
            guard let next = nextContent(after: first) else { return (empty, bodyStart) }
            first = next
        }
        let start = try contentStart(first)
        let firstText = text[start..<lines[first].end]
        guard !firstText.hasPrefix("---"), !firstText.hasPrefix("..."), !firstText.hasPrefix("%") else {
            throw Unsupported(reason: "The file has YAML document markers or directives.")
        }
        let root = try mapping(column: lines[first].indent, line: first, start: start)
        guard nextContent(after: root.lastLine) == nil else {
            throw Unsupported(reason: "Something follows the top-level keys at a lower indent.")
        }
        return (root, bodyStart)
    }

    /// A line that holds only `---`, maybe with a comment after it.
    private func isDocumentStart(_ line: Int) -> Bool {
        let content = text[lines[line].start..<lines[line].end]
        guard content.hasPrefix("---") else { return false }
        let rest = content.dropFirst(3).drop { $0 == " " || $0 == "\t" }
        return rest.isEmpty || (rest.first == "#" && content.dropFirst(3).first?.isWhitespace == true)
    }

    // MARK: Structure

    /// A block mapping whose first key starts at `start`, then one key per line at `column`.
    private func mapping(column: Int, line: Int, start: String.Index) throws(Unsupported) -> YAMLLines.Mapping {
        var entries = [try entry(line: line, start: start, column: column)]
        while let next = nextContent(after: entries[entries.count - 1].lastLine), lines[next].indent >= column {
            guard lines[next].indent == column else {
                throw Unsupported(reason: "Line \(next + 1) is indented more than the keys around it.")
            }
            entries.append(try entry(line: next, start: try contentStart(next), column: column))
        }
        return YAMLLines.Mapping(column: column, entries: entries)
    }

    private func entry(line: Int, start: String.Index, column: Int) throws(Unsupported) -> YAMLLines.Entry {
        let end = lines[line].end
        guard let (key, colon) = Self.key(in: text[start..<end]) else {
            throw Unsupported(reason: "Line \(line + 1) should start with a key.")
        }
        let colonEnd = text.index(after: colon)
        let startsLine = start == text.index(lines[line].start, offsetBy: lines[line].indent)
        func entry(_ value: YAMLLines.Value, through lastLine: Int) -> YAMLLines.Entry {
            YAMLLines.Entry(key: key, line: line, column: column, colonEnd: colonEnd, value: value, lastLine: lastLine, startsLine: startsLine)
        }

        if let valueStart = text[colonEnd..<end].firstIndex(where: { $0 != " " && $0 != "\t" }), text[valueStart] != "#" {
            let inline = try inline(at: valueStart, line: line, parentColumn: column)
            return entry(.inline(inline), through: inline.lastLine)
        }
        // Nothing after the colon: the value is on the lines below, or there is none.
        if let next = nextContent(after: line) {
            if lines[next].indent > column {
                let (value, lastLine) = try block(line: next, parentColumn: column)
                return entry(value, through: lastLine)
            }
            // A list may sit at its key's own column.
            if lines[next].indent == column, isDash(at: try contentStart(next), line: next) {
                let sequence = try sequence(column: column, line: next)
                return entry(.sequence(sequence), through: sequence.lastLine)
            }
        }
        return entry(.empty, through: line)
    }

    /// The nested value that starts on `line`, under a key or dash at `parentColumn`.
    private func block(line: Int, parentColumn: Int) throws(Unsupported) -> (YAMLLines.Value, Int) {
        let start = try contentStart(line)
        if isDash(at: start, line: line) {
            let sequence = try sequence(column: lines[line].indent, line: line)
            return (.sequence(sequence), sequence.lastLine)
        }
        if Self.key(in: text[start..<lines[line].end]) != nil {
            let mapping = try mapping(column: lines[line].indent, line: line, start: start)
            return (.mapping(mapping), mapping.lastLine)
        }
        let inline = try inline(at: start, line: line, parentColumn: parentColumn)
        return (.inline(inline), inline.lastLine)
    }

    private func sequence(column: Int, line: Int) throws(Unsupported) -> YAMLLines.Sequence {
        var items = [try item(line: line, column: column)]
        while let next = nextContent(after: items[items.count - 1].lastLine), lines[next].indent >= column {
            guard lines[next].indent == column, isDash(at: try contentStart(next), line: next) else {
                if lines[next].indent == column { break }
                throw Unsupported(reason: "Line \(next + 1) is indented more than the list around it.")
            }
            items.append(try item(line: next, column: column))
        }
        return YAMLLines.Sequence(column: column, items: items)
    }

    private func item(line: Int, column: Int) throws(Unsupported) -> YAMLLines.Item {
        let end = lines[line].end
        let afterDash = text.index(after: try contentStart(line))
        if let start = text[afterDash..<end].firstIndex(where: { $0 != " " }), text[start] != "#" {
            guard text[start] != "\t", !isDash(at: start, line: line), text[start] != "?" else {
                throw Unsupported(reason: "Line \(line + 1) has a list item this reader doesn't follow.")
            }
            if Self.key(in: text[start..<end]) != nil {
                let itemColumn = text.distance(from: lines[line].start, to: start)
                let mapping = try mapping(column: itemColumn, line: line, start: start)
                return YAMLLines.Item(line: line, value: .mapping(mapping), lastLine: mapping.lastLine)
            }
            let inline = try inline(at: start, line: line, parentColumn: column)
            return YAMLLines.Item(line: line, value: .inline(inline), lastLine: inline.lastLine)
        }
        if let next = nextContent(after: line), lines[next].indent > column {
            let (value, lastLine) = try block(line: next, parentColumn: column)
            return YAMLLines.Item(line: line, value: value, lastLine: lastLine)
        }
        return YAMLLines.Item(line: line, value: .empty, lastLine: line)
    }

    // MARK: Values

    /// A value written in place at `start`, under a key or dash at `parentColumn`.
    private func inline(at start: String.Index, line: Int, parentColumn: Int) throws(Unsupported) -> YAMLLines.Inline {
        let kind: YAMLLines.Inline.Kind
        switch text[start] {
        case "'", "\"", "[", "{":
            let isQuote = text[start] == "'" || text[start] == "\""
            guard let close = isQuote ? closingQuote(start) : closingBracket(start) else {
                throw Unsupported(reason: "A quote or bracket on line \(line + 1) isn't closed.")
            }
            kind = switch text[start] {
            case "'": .singleQuoted
            case "\"": .doubleQuoted
            case "[": .flowSequence
            default: .flowMapping
            }
            let range = start..<text.index(after: close)
            let lastLine = self.line(containing: close, from: line)
            let rest = text[range.upperBound..<lines[lastLine].end].drop { $0 == " " || $0 == "\t" }
            guard rest.isEmpty || rest.first == "#" else {
                throw Unsupported(reason: "Text follows a closing quote or bracket on line \(lastLine + 1).")
            }
            return YAMLLines.Inline(kind: kind, range: range, line: line, lastLine: lastLine)
        case "|", ">":
            kind = .block
        case "&", "*", "!":
            kind = .other
        default:
            kind = .plain
        }
        // A plain scalar may go on over more lines indented past its key, and a comment ends it. Block scalars
        // and nodes with an anchor or tag take every deeper line, including ones that look like comments.
        let range = start..<valueEnd(from: start, to: lines[line].end)
        let lastLine = lastDeeperLine(after: line, than: parentColumn, stoppingAtComments: kind == .plain)
        return YAMLLines.Inline(kind: kind, range: range, line: line, lastLine: lastLine)
    }

    /// The end of a value on its line: before a comment and the spaces ahead of it.
    private func valueEnd(from start: String.Index, to end: String.Index) -> String.Index {
        var previous: Character = " "
        var valueEnd = end
        for index in text[start..<end].indices {
            if text[index] == "#", previous == " " || previous == "\t" {
                valueEnd = index
                break
            }
            previous = text[index]
        }
        while valueEnd > start, text[text.index(before: valueEnd)] == " " || text[text.index(before: valueEnd)] == "\t" {
            valueEnd = text.index(before: valueEnd)
        }
        return valueEnd
    }

    private func lastDeeperLine(after line: Int, than column: Int, stoppingAtComments: Bool) -> Int {
        var last = line
        for index in lines.indices.dropFirst(line + 1) {
            if lines[index].isBlank { continue }
            if lines[index].indent <= column || (stoppingAtComments && lines[index].isComment) { break }
            last = index
        }
        return last
    }

    /// The quote that closes the one at `open`, maybe on a later line.
    private func closingQuote(_ open: String.Index) -> String.Index? {
        let quote = text[open]
        var index = text.index(after: open)
        while index < text.endIndex {
            if quote == "\"", text[index] == "\\" {
                index = text.index(after: index)
                guard index < text.endIndex else { return nil }
            } else if text[index] == quote {
                // Inside single quotes, `''` is one quote.
                let next = text.index(after: index)
                guard quote == "'", next < text.endIndex, text[next] == "'" else { return index }
                index = next
            }
            index = text.index(after: index)
        }
        return nil
    }

    /// The bracket that closes the flow list or mapping opened at `open`, maybe on a later line.
    private func closingBracket(_ open: String.Index) -> String.Index? {
        var depth = 0
        var previous: Character = " "
        var index = open
        while index < text.endIndex {
            switch text[index] {
            case "[", "{":
                depth += 1
            case "]", "}":
                depth -= 1
                if depth == 0 { return index }
            case "'", "\"":
                // A quote opens a quoted item only at its start, so `it's` stays plain.
                guard previous.isWhitespace || "[{,:".contains(previous) else { break }
                guard let close = closingQuote(index) else { return nil }
                index = close
            case "#" where previous.isWhitespace:
                guard let lineEnd = text[index...].firstIndex(where: \.isNewline) else { return nil }
                index = lineEnd
            default:
                break
            }
            previous = text[index]
            index = text.index(after: index)
        }
        return nil
    }

    // MARK: Lines

    private func nextContent(after line: Int) -> Int? {
        lines.indices.dropFirst(line + 1).first { !lines[$0].isFiller }
    }

    private func contentStart(_ line: Int) throws(Unsupported) -> String.Index {
        let start = text.index(lines[line].start, offsetBy: lines[line].indent)
        guard text[start] != "\t" else { throw Unsupported(reason: "Line \(line + 1) is indented with a tab.") }
        return start
    }

    private func isDash(at index: String.Index, line: Int) -> Bool {
        guard text[index] == "-" else { return false }
        let next = text.index(after: index)
        return next == lines[line].end || text[next] == " " || text[next] == "\t"
    }

    private func line(containing index: String.Index, from first: Int) -> Int {
        lines.indices.dropFirst(first).first { index < lines[$0].next } ?? lines.count - 1
    }

    /// The key at the start of `text` and the index of the colon that ends it, when `text` starts a key.
    /// A plain key ends at the first colon followed by a space or the end of the line, so `a:b` is one scalar.
    static func key(in text: Substring) -> (key: String, colon: String.Index)? {
        guard let first = text.first else { return nil }
        if first == "'" || first == "\"" {
            guard let close = closingQuoteOnLine(text),
                  let colon = text[text.index(after: close)...].firstIndex(where: { $0 != " " }), text[colon] == ":",
                  isValueIndicator(colon, in: text),
                  let key = decodeQuoted(text[...close]) else { return nil }
            return (key, colon)
        }
        guard !"[]{}?&*!|>%@`#,".contains(first), !(first == "-" && text.dropFirst().first?.isWhitespace != false) else { return nil }
        var previous: Character = " "
        for index in text.indices {
            if text[index] == "#", previous.isWhitespace { return nil }
            if text[index] == ":", isValueIndicator(index, in: text) {
                let key = text[..<index].trimmingCharacters(in: .whitespaces)
                return key.isEmpty ? nil : (key, index)
            }
            previous = text[index]
        }
        return nil
    }

    private static func isValueIndicator(_ colon: Substring.Index, in text: Substring) -> Bool {
        let next = text.index(after: colon)
        return next == text.endIndex || text[next] == " " || text[next] == "\t"
    }

    /// The quote that closes the one `text` starts with, within `text`.
    static func closingQuoteOnLine(_ text: Substring) -> Substring.Index? {
        let quote = text[text.startIndex]
        var index = text.index(after: text.startIndex)
        while index < text.endIndex {
            if quote == "\"", text[index] == "\\" {
                index = text.index(after: index)
                guard index < text.endIndex else { return nil }
            } else if text[index] == quote {
                let next = text.index(after: index)
                guard quote == "'", next < text.endIndex, text[next] == "'" else { return index }
                index = next
            }
            index = text.index(after: index)
        }
        return nil
    }

    private static func decodeQuoted(_ text: Substring) -> String? {
        if text.first == "'" {
            return text.dropFirst().dropLast().replacingOccurrences(of: "''", with: "'")
        }
        // Yams knows every escape a double-quoted scalar can hold.
        return (try? Yams.compose(yaml: String(text)))?.scalar?.string
    }
}

// MARK: - Writing

extension YAMLLines {
    /// Text to put in place of a range of the original.
    struct Edit {
        let range: Range<String.Index>
        let replacement: String
        /// The whole lines a removal takes.
        var removedLines: ClosedRange<Int>? = nil
    }

    func applying(_ edits: [Edit]) throws(Unsupported) -> String {
        let sorted = joiningRemovals(edits).enumerated().sorted {
            ($0.element.range.lowerBound, $0.offset) < ($1.element.range.lowerBound, $1.offset)
        }.map(\.element)
        var result = ""
        var position = text.startIndex
        for edit in sorted {
            guard edit.range.lowerBound >= position else { throw Unsupported(reason: "Two edits overlap.") }
            result += text[position..<edit.range.lowerBound]
            result += edit.replacement
            position = edit.range.upperBound
        }
        return result + text[position...]
    }

    /// Removals of lines that touch become one. On a last line without a line break, a removal takes the
    /// break before its first line, and a removal of the line above would take that same break.
    private func joiningRemovals(_ edits: [Edit]) -> [Edit] {
        var runs: [ClosedRange<Int>] = []
        for lines in edits.compactMap(\.removedLines).sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if let last = runs.last, lines.lowerBound <= last.upperBound + 1 {
                runs[runs.count - 1] = last.lowerBound...max(last.upperBound, lines.upperBound)
            } else {
                runs.append(lines)
            }
        }
        return edits.filter { $0.removedLines == nil } + runs.map { removingLines($0.lowerBound, through: $0.upperBound) }
    }

    /// Puts `value` where the entry's value is, keeping the key and a comment on its line. Only a value that
    /// sits on the key's line, or no value at all, can be replaced.
    func replacingValue(of entry: Entry, with value: String) throws(Unsupported) -> Edit {
        switch entry.value {
        case .empty:
            return Edit(range: entry.colonEnd..<entry.colonEnd, replacement: " " + value)
        case .inline(let inline) where inline.kind == .other:
            throw Unsupported(reason: "The value of \(entry.key) has an anchor, an alias or a tag.")
        case .inline(let inline) where inline.line == entry.line && inline.lastLine == entry.line:
            return Edit(range: inline.range, replacement: value)
        case .inline, .mapping, .sequence:
            throw Unsupported(reason: "The value of \(entry.key) runs over several lines.")
        }
    }

    /// Removes an entry and its value.
    func removing(_ entry: Entry) throws(Unsupported) -> Edit {
        // The first key of a list item shares its line with the dash, so its lines can't go on their own.
        guard entry.startsLine else { throw Unsupported(reason: "\(entry.key) shares its line with a list dash.") }
        guard !Self.hasMultiLineScalar(entry.value, startingOn: entry.line) else {
            throw Unsupported(reason: "\(entry.key) holds a value that runs over several lines.")
        }
        return removingLines(entry.line, through: entry.lastLine)
    }

    func removing(_ item: Item) throws(Unsupported) -> Edit {
        guard !Self.hasMultiLineScalar(item.value, startingOn: item.line) else {
            throw Unsupported(reason: "The item on line \(item.line + 1) runs over several lines.")
        }
        return removingLines(item.line, through: item.lastLine)
    }

    /// Whether a value written in place, here or anywhere under it, runs past the line of its key or dash.
    private static func hasMultiLineScalar(_ value: Value, startingOn line: Int) -> Bool {
        switch value {
        case .empty: false
        case .inline(let inline): inline.line != line || inline.lastLine != line
        case .mapping(let mapping): mapping.entries.contains { hasMultiLineScalar($0.value, startingOn: $0.line) }
        case .sequence(let sequence): sequence.items.contains { hasMultiLineScalar($0.value, startingOn: $0.line) }
        }
    }

    private func removingLines(_ first: Int, through last: Int) -> Edit {
        // Without a line break on the last line, the break before the first one goes instead.
        if lines[last].next == lines[last].end, first > 0 {
            return Edit(range: lines[first - 1].end..<lines[last].end, replacement: "", removedLines: first...last)
        }
        return Edit(range: lines[first].start..<lines[last].next, replacement: "", removedLines: first...last)
    }

    func inserting(_ newLines: [String], after line: Int) -> Edit {
        let end = lines[line].end
        return Edit(range: end..<end, replacement: newLines.map { newline + $0 }.joined())
    }

    func inserting(_ newLines: [String], before line: Int) -> Edit {
        let start = lines[line].start
        return Edit(range: start..<start, replacement: newLines.map { $0 + newline }.joined())
    }

    /// Puts `newLines` under a key that holds nothing yet: `key:` alone, or `{}`, `[]`, `null` or `~`
    /// written on the key's line, like the `summaries: {}` Obsidian writes. A comment after the value
    /// stays. `nil` when the key holds something.
    func filling(_ entry: Entry, with newLines: [String]) -> [Edit]? {
        switch entry.value {
        case .empty:
            return [inserting(newLines, after: entry.line)]
        case .inline(let inline) where inline.line == entry.line && inline.lastLine == entry.line && holdsNothing(inline):
            return [Edit(range: entry.colonEnd..<inline.range.upperBound, replacement: ""), inserting(newLines, after: entry.line)]
        case .inline, .mapping, .sequence:
            return nil
        }
    }

    private func holdsNothing(_ inline: Inline) -> Bool {
        let value = text[inline.range]
        switch inline.kind {
        case .flowMapping, .flowSequence:
            return value.dropFirst().dropLast().allSatisfy { $0 == " " || $0 == "\t" }
        case .plain:
            return ["null", "Null", "NULL", "~"].contains(value)
        case .singleQuoted, .doubleQuoted, .block, .other:
            return false
        }
    }

    /// Adds a key with its lines to `mapping`, after the keys that come before it in `order`, the order they
    /// are usually written in. Without one of those, it goes before the first key that comes after it, and
    /// without either, last.
    func inserting(_ newLines: [String], key: String, into mapping: Mapping, order: [String]) -> Edit {
        guard let last = mapping.entries.last else { return appending(newLines) }
        if let rank = order.firstIndex(of: key) {
            let ranked = mapping.entries.compactMap { entry in order.firstIndex(of: entry.key).map { (entry: entry, rank: $0) } }
            if let previous = ranked.filter({ $0.rank < rank }).max(by: { $0.rank < $1.rank }) {
                return inserting(newLines, after: previous.entry.lastLine)
            }
            if let next = ranked.filter({ $0.rank > rank }).min(by: { $0.rank < $1.rank }), next.entry.startsLine {
                return inserting(newLines, before: firstLine(of: next.entry))
            }
        }
        return inserting(newLines, after: last.lastLine)
    }

    /// The entry's key line, or the comments right above it, which most likely describe it. Comments at the
    /// very top of the file, or right after its `---`, are taken to describe the whole file instead.
    private func firstLine(of entry: Entry) -> Int {
        var line = entry.line
        while line > 0, lines[line - 1].isComment, lines[line - 1].indent == entry.column { line -= 1 }
        return line == bodyStart ? entry.line : line
    }

    private func appending(_ newLines: [String]) -> Edit {
        let end = text.endIndex
        if let last = lines.last, last.next == last.end {
            return Edit(range: end..<end, replacement: newLines.map { newline + $0 }.joined())
        }
        return Edit(range: end..<end, replacement: newLines.map { $0 + newline }.joined())
    }

    /// `key: value` at `column`, or `key:` alone for a key whose value goes on the lines below.
    func entryLine(_ key: String, _ value: String? = nil, column: Int) -> String {
        String(repeating: " ", count: column) + key + ":" + (value.map { " " + $0 } ?? "")
    }

    /// `- value` with its dash at `column`.
    func itemLine(_ value: String, column: Int) -> String {
        String(repeating: " ", count: column) + "- " + value
    }

    // MARK: Flow lists

    /// The text of each item of a flow list written on one line, like `[a, 'b, c']`, without the spaces
    /// around it. Nested lists, mappings and comments throw.
    func flowItems(of list: Inline) throws(Unsupported) -> [Range<String.Index>] {
        guard list.kind == .flowSequence, list.line == list.lastLine else {
            throw Unsupported(reason: "The list on line \(list.line + 1) isn't a flow list on one line.")
        }
        let inner = text.index(after: list.range.lowerBound)..<text.index(before: list.range.upperBound)
        var items: [Range<String.Index>] = []
        var start = inner.lowerBound
        var index = inner.lowerBound
        while index < inner.upperBound {
            switch text[index] {
            case "'", "\"":
                // A quote opens a quoted item only at the item's start, so `it's` stays plain.
                guard text[start..<index].allSatisfy(\.isWhitespace) else { break }
                guard let close = Parser.closingQuoteOnLine(text[index..<inner.upperBound]) else {
                    throw Unsupported(reason: "A quote in the list on line \(list.line + 1) isn't closed.")
                }
                index = close
            case "[", "{":
                throw Unsupported(reason: "The list on line \(list.line + 1) holds more than plain items.")
            case "#" where text[start..<index].allSatisfy(\.isWhitespace) || text[text.index(before: index)].isWhitespace:
                // After a space `#` starts a comment, but `c#` is one item.
                throw Unsupported(reason: "The list on line \(list.line + 1) has a comment inside.")
            case ",":
                items.append(trimmed(start..<index))
                start = text.index(after: index)
            default:
                break
            }
            index = text.index(after: index)
        }
        // A comma may end the list, but no item can be empty.
        let last = trimmed(start..<inner.upperBound)
        if !last.isEmpty { items.append(last) }
        guard !items.contains(where: \.isEmpty) else {
            throw Unsupported(reason: "The list on line \(list.line + 1) has an empty item.")
        }
        return items
    }

    /// Adds items to the end of a one-line flow list, with the separator its items already use.
    func appending(_ newItems: [String], toFlowList list: Inline) throws(Unsupported) -> Edit {
        let items = try flowItems(of: list)
        guard let last = items.last else {
            let inner = text.index(after: list.range.lowerBound)..<text.index(before: list.range.upperBound)
            return Edit(range: inner, replacement: newItems.joined(separator: ", "))
        }
        let separator = items.count > 1 ? String(text[items[0].upperBound..<items[1].lowerBound]) : ", "
        return Edit(range: last.upperBound..<last.upperBound, replacement: newItems.map { separator + $0 }.joined())
    }

    /// Removes the items at `indexes` from a flow list, joining the rest with the separator after its first item.
    func removing(_ indexes: [Int], fromFlowList list: Inline) throws(Unsupported) -> Edit {
        let items = try flowItems(of: list)
        guard let first = items.first, let last = items.last, indexes.allSatisfy(items.indices.contains) else {
            throw Unsupported(reason: "The list on line \(list.line + 1) doesn't have those items.")
        }
        let separator = items.count > 1 ? String(text[items[0].upperBound..<items[1].lowerBound]) : ", "
        let kept = items.indices.filter { !indexes.contains($0) }.map { String(text[items[$0]]) }
        return Edit(range: first.lowerBound..<last.upperBound, replacement: kept.joined(separator: separator))
    }

    private func trimmed(_ range: Range<String.Index>) -> Range<String.Index> {
        var lower = range.lowerBound
        var upper = range.upperBound
        while lower < upper, text[lower] == " " || text[lower] == "\t" { lower = text.index(after: lower) }
        while upper > lower, text[text.index(before: upper)] == " " || text[text.index(before: upper)] == "\t" { upper = text.index(before: upper) }
        return lower..<upper
    }
}
