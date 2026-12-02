import Foundation
import Markdown

/// A footnote reference in reading view: `[^label]`, or an inline footnote, `^[text]`.
public struct FootnoteMark: Equatable, Sendable {
    /// 1 for the first footnote the note refers to, and so on, which is how Obsidian numbers them, named ones too.
    public var number: Int
    /// `nil` for an inline footnote.
    public var label: String?
    /// An inline footnote's text, until numbering moves it to the note's list of footnotes.
    var inline: [InlineRun]?
}

/// A footnote in the list at the end of reading view.
public struct Footnote: Equatable, Sendable {
    public let number: Int
    /// `nil` for an inline footnote.
    public let label: String?
    public let blocks: [Block]
    /// The top-level block that holds the footnote's first reference, where its back link goes.
    public let referenceBlock: Int?
}

/// `[^label]: text` on a line of its own, continued by the lines under it indented two spaces or more.
struct FootnoteDefinition: Equatable {
    let label: String
    /// The text after the label, with the continuation lines' indentation taken off.
    let text: String
    /// The zero-based line it starts on, in the text it came from.
    let line: Int
}

/// A click on a footnote reference goes to its definition, and one on a definition's label back to the reference.
/// Reading view numbers its footnotes, so there the label is the number.
public struct FootnoteLink: Equatable, Sendable {
    public enum Destination: String, Sendable {
        case definition, reference
    }

    public let destination: Destination
    public let label: String

    public init(_ destination: Destination, label: String) {
        self.destination = destination
        self.label = label
    }

    public init?(url: URL) {
        guard url.scheme == Self.scheme, let host = url.host(), let destination = Destination(rawValue: host) else { return nil }
        let label = String(url.path(percentEncoded: false).dropFirst())
        guard !label.isEmpty else { return nil }
        self.init(destination, label: label)
    }

    public var url: URL? {
        var components = URLComponents()
        components.scheme = Self.scheme
        components.host = destination.rawValue
        components.path = "/" + label
        return components.url
    }

    private static let scheme = "obsidian-swift-footnote"
}

extension ReadingModel {
    /// The labels the note's footnote definitions give, by `Footnotes.key(of:)`, while
    /// `blocks(for:strictLineBreaks:)` reads a note. A reference to one of them, and an inline footnote, become
    /// footnote marks. Without them, both stay text.
    @TaskLocal static var footnoteLabels: Set<String>?
}

/// Obsidian's footnotes, which it reads much as markdown-it-footnote does. A reference whose label nothing defines
/// stays text, and a definition nothing refers to doesn't show. Labels match whatever their case, and when two
/// definitions share a label, the last one counts.
public enum Footnotes {
    /// What a label matches by: Obsidian lowercases them.
    static func key(of label: some StringProtocol) -> String {
        label.lowercased()
    }

    // MARK: Definitions

    /// `text` with the lines of its top-level definitions left empty, so the rest keeps its line numbers, and the
    /// definitions. A definition inside a quote or a list item stays where it is, with a backslash before its `[`, so
    /// the parser can't take `[^1]: https://…` for a link reference definition. Code, HTML blocks and comments keep
    /// what they hold as written.
    static func extract(from text: String) -> (text: String, definitions: [FootnoteDefinition]) {
        guard text.contains("[^") else { return (text, []) }
        let lines = Lines(text)
        let literal = LiteralText(text, detectsFrontmatter: false)
        var kept = ""
        var definitions: [FootnoteDefinition] = []
        var index = 0
        while index < lines.count {
            let content = lines.content(index)
            if let (label, first) = Self.definition(in: content), !literal.holds(content.firstIndex(of: "[")) {
                var body = [String(first)]
                var end = index + 1
                while let next = continuation(after: end, in: lines) {
                    body += (end..<next).map { _ in "" }
                    body.append(dedented(lines.content(next)))
                    end = next + 1
                }
                definitions.append(FootnoteDefinition(label: label, text: body.joined(separator: "\n"), line: index))
                for line in index..<end {
                    kept += lines.terminator(line)
                }
                index = end
                continue
            }
            if let opening = Self.definitionOpening(in: content), !literal.holds(opening) {
                kept += String(content[..<opening]) + "\\" + String(content[opening...]) + String(lines.terminator(index))
            } else {
                kept += lines.full(index)
            }
            index += 1
        }
        return (kept, definitions)
    }

    /// The label and first line of a definition that opens `line`, after up to three spaces.
    static func definition(in line: Substring) -> (label: String, text: Substring)? {
        guard let match = line.prefixMatch(of: /[ ]{0,3}\[\^(?<label>[^\[\]\s]+)\]:[ \t]*/) else { return nil }
        return (String(match.output.label), line[match.range.upperBound...])
    }

    /// Where the `[` is of a `[^label]:` that opens `line` after nothing but indentation, quote marks, list markers
    /// and task boxes: anywhere the parser could read a link reference definition. A backslash there keeps it text.
    static func definitionOpening(in line: Substring) -> String.Index? {
        guard let opening = line.range(of: "[^")?.lowerBound,
              line[..<opening].unicodeScalars.allSatisfy(containerMarks.contains),
              line[opening...].prefixMatch(of: /\[\^[^\[\]\s]+\]:/) != nil else { return nil }
        return opening
    }

    /// The same characters `LivePreviewTracker.definitionLabels` lets come before a definition.
    private static let containerMarks = CharacterSet(charactersIn: " \t>-+*.)0123456789[]xX")

    /// `text` with a backslash in place of the `[` of every `[^label]:` that opens a line, for the parse behind the
    /// editor, which reads the note's own text and needs every range to stay where it is.
    static func neutralizingDefinitions(in text: String) -> String {
        guard text.contains("[^") else { return text }
        var bytes: [UInt8]?
        var lineStart = text.startIndex
        while lineStart < text.endIndex {
            let end = lineEnd(after: lineStart, in: text)
            if let opening = definitionOpening(in: text[lineStart..<end]) {
                bytes = bytes ?? Array(text.utf8)
                bytes?[text.utf8.distance(from: text.startIndex, to: opening)] = UInt8(ascii: "\\")
            }
            guard end < text.endIndex else { break }
            lineStart = text.unicodeScalars.index(after: end)
        }
        return bytes.map { String(decoding: $0, as: UTF8.self) } ?? text
    }

    private static func lineEnd(after index: String.Index, in text: String) -> String.Index {
        text.unicodeScalars[index...].firstIndex { $0 == "\n" || $0 == "\r" } ?? text.endIndex
    }

    /// The next line that carries on the definition that ended just before `start`: an indented one, after any
    /// blank lines.
    private static func continuation(after start: Int, in lines: Lines) -> Int? {
        var index = start
        while index < lines.count, lines.content(index).allSatisfy({ $0 == " " || $0 == "\t" }) {
            index += 1
        }
        guard index < lines.count else { return nil }
        let line = lines.content(index)
        guard line.hasPrefix("  ") || line.hasPrefix("\t"), definition(in: line) == nil else { return nil }
        return index
    }

    /// A continuation line with up to four spaces, or a tab, of indentation taken off.
    private static func dedented(_ line: Substring) -> String {
        if line.hasPrefix("\t") { return String(line.dropFirst()) }
        return String(line.dropFirst(min(4, line.prefix { $0 == " " }.count)))
    }

    /// The places in a text where footnote syntax is only text: code, HTML blocks and comments, at any depth.
    private struct LiteralText {
        private let blocks: CommentRanges<String.Index>
        private let comments: CommentRanges<String.Index>

        init(_ text: String, detectsFrontmatter: Bool) {
            let note = ParsedNote(text, detectsFrontmatter: detectsFrontmatter)
            blocks = CommentRanges(ranges: Self.ranges(in: note.document, map: note.map))
            comments = CommentRanges(ranges: note.comments())
        }

        func holds(_ index: String.Index?) -> Bool {
            guard let index else { return false }
            return blocks.holds(index) || comments.holds(index)
        }

        private static func ranges(in markup: Markup, map: SourceMap) -> [Range<String.Index>] {
            if markup is CodeBlock || markup is HTMLBlock || markup is InlineCode {
                return markup.range.flatMap(map.range(of:)).map { [$0] } ?? []
            }
            guard markup.childrenHaveSourceRanges else { return [] }
            return markup.children.flatMap { ranges(in: $0, map: map) }
        }
    }

    /// A text's lines, each with the line break that ends it, which is LF, CR or CRLF as the parser counts them.
    private struct Lines {
        let text: String
        private var starts: [String.Index] = []
        private var contentEnds: [String.Index] = []

        init(_ text: String) {
            self.text = text
            let scalars = text.unicodeScalars
            var start = scalars.startIndex
            var index = start
            while index < scalars.endIndex {
                let scalar = scalars[index]
                guard scalar == "\n" || scalar == "\r" else {
                    index = scalars.index(after: index)
                    continue
                }
                starts.append(start)
                contentEnds.append(index)
                index = scalars.index(after: index)
                if scalar == "\r", index < scalars.endIndex, scalars[index] == "\n" {
                    index = scalars.index(after: index)
                }
                start = index
            }
            if start < scalars.endIndex {
                starts.append(start)
                contentEnds.append(scalars.endIndex)
            }
        }

        var count: Int { starts.count }

        func content(_ line: Int) -> Substring {
            text[starts[line]..<contentEnds[line]]
        }

        func terminator(_ line: Int) -> Substring {
            text[contentEnds[line]..<(line + 1 < count ? starts[line + 1] : text.endIndex)]
        }

        func full(_ line: Int) -> Substring {
            text[starts[line]..<(line + 1 < count ? starts[line + 1] : text.endIndex)]
        }
    }

    // MARK: References

    /// The runs with each `[^label]` whose label is in `labels`, and each `^[inline footnote]`, made a footnote mark.
    /// A reference that opens a line and has a `:` after it is a definition, which stays text.
    static func mark(_ runs: [InlineRun], labels: Set<String>) -> [InlineRun] {
        markReferences(markInline(runs, labels: labels), labels: labels)
    }

    private static func markInline(_ runs: [InlineRun], labels: Set<String>) -> [InlineRun] {
        guard runs.contains(where: { $0.kind == .text && $0.text.contains("^[") }) else { return runs }
        var pending = runs
        var result: [InlineRun] = []
        var index = 0
        while index < pending.count {
            let run = pending[index]
            guard run.kind == .text, let caret = run.text.range(of: "^["),
                  let closing = closingBracket(in: pending, from: (index, caret.upperBound)) else {
                result.append(run)
                index += 1
                continue
            }
            if caret.lowerBound > run.text.startIndex {
                result.append(piece(of: run, run.text[..<caret.lowerBound]))
            }
            var content: [InlineRun] = []
            if closing.run == index {
                content.append(piece(of: run, run.text[caret.upperBound..<closing.at]))
            } else {
                content.append(piece(of: run, run.text[caret.upperBound...]))
                content += pending[(index + 1)..<closing.run]
                let last = pending[closing.run]
                content.append(piece(of: last, last.text[..<closing.at]))
            }
            content.removeAll { $0.kind == .text && $0.text.isEmpty }
            let mark = FootnoteMark(number: 0, label: nil, inline: mark(content, labels: labels))
            result.append(InlineRun(text: "", kind: .footnote(mark), style: run.style, highlight: run.highlight))
            // What follows the bracket can hold another footnote.
            let last = pending[closing.run]
            pending[closing.run] = piece(of: last, last.text[last.text.index(after: closing.at)...])
            index = closing.run
        }
        return result.filter { !($0.kind == .text && $0.text.isEmpty) }
    }

    /// The `]` that closes a bracket opened right before `start`, counting the brackets in plain text in between.
    private static func closingBracket(in runs: [InlineRun], from start: (run: Int, at: String.Index)) -> (run: Int, at: String.Index)? {
        var depth = 1
        for index in start.run..<runs.count where runs[index].kind == .text {
            let text = runs[index].text
            var position = index == start.run ? start.at : text.startIndex
            while position < text.endIndex {
                if text[position] == "[" { depth += 1 }
                if text[position] == "]" {
                    depth -= 1
                    if depth == 0 { return (index, position) }
                }
                position = text.index(after: position)
            }
        }
        return nil
    }

    private static func markReferences(_ runs: [InlineRun], labels: Set<String>) -> [InlineRun] {
        guard !labels.isEmpty, runs.contains(where: { $0.kind == .text && $0.text.contains("[^") }) else { return runs }
        var result: [InlineRun] = []
        for (index, run) in runs.enumerated() {
            guard run.kind == .text, run.text.contains("[^") else {
                result.append(run)
                continue
            }
            let opensLine = index == 0 || runs[index - 1].kind == .lineBreak
            var cursor = run.text.startIndex
            for match in run.text.matches(of: referencePattern) {
                let label = String(match.output.label)
                let isDefinition = opensLine && match.range.lowerBound == run.text.startIndex
                    && run.text[match.range.upperBound...].hasPrefix(":")
                guard labels.contains(key(of: label)), !isDefinition else { continue }
                if cursor < match.range.lowerBound {
                    result.append(piece(of: run, run.text[cursor..<match.range.lowerBound]))
                }
                let mark = FootnoteMark(number: 0, label: label, inline: nil)
                result.append(InlineRun(text: "", kind: .footnote(mark), style: run.style, highlight: run.highlight))
                cursor = match.range.upperBound
            }
            if cursor < run.text.endIndex {
                result.append(piece(of: run, run.text[cursor...]))
            }
        }
        return result
    }

    private static func piece(of run: InlineRun, _ text: Substring) -> InlineRun {
        var piece = run
        piece.text = String(text)
        return piece
    }

    // MARK: Numbering

    /// The blocks with their footnote marks numbered in the order the note refers to them, and the footnotes they
    /// refer to, each with its definition parsed by `parse`. The marks in a footnote come after the note's own.
    static func number(_ blocks: [Block], definitions: [FootnoteDefinition], parse: @escaping (FootnoteDefinition) -> [Block]) -> (blocks: [Block], footnotes: [Footnote]) {
        var numbering = Numbering(definitions: definitions, parse: parse)
        let numbered = blocks.enumerated().map { index, block in numbering.walk(block, top: index) }
        var index = 0
        while index < numbering.footnotes.count {
            let footnote = numbering.footnotes[index]
            let walked = footnote.blocks.map { numbering.walk($0, top: blocks.count) }
            numbering.footnotes[index] = Footnote(number: footnote.number, label: footnote.label, blocks: walked, referenceBlock: footnote.referenceBlock)
            index += 1
        }
        return (numbered, numbering.footnotes)
    }

    private struct Numbering {
        let definitions: [String: FootnoteDefinition]
        let parse: (FootnoteDefinition) -> [Block]
        var numbers: [String: Int] = [:]
        var footnotes: [Footnote] = []

        init(definitions: [FootnoteDefinition], parse: @escaping (FootnoteDefinition) -> [Block]) {
            self.definitions = Dictionary(definitions.map { (key(of: $0.label), $0) }, uniquingKeysWith: { _, last in last })
            self.parse = parse
        }

        mutating func walk(_ block: Block, top: Int) -> Block {
            switch block {
            case .heading(let level, let runs):
                return .heading(level: level, runs: walk(runs, top: top))
            case .paragraph(let runs):
                return .paragraph(walk(runs, top: top))
            case .list(let list):
                let items = list.items.map { item in
                    ListBlock.Item(isDone: item.isDone, blocks: item.blocks.map { walk($0, top: top) }, blockID: item.blockID, line: item.line)
                }
                return .list(ListBlock(isOrdered: list.isOrdered, start: list.start, items: items))
            case .quote(let blocks):
                return .quote(blocks.map { walk($0, top: top) })
            case .callout(var callout):
                callout = Callout(kind: callout.kind, title: walk(callout.title, top: top), blocks: callout.blocks, fold: callout.fold, line: callout.line)
                callout.blocks = callout.blocks.map { walk($0, top: top) }
                return .callout(callout)
            case .table(let table):
                let header = table.header.map { walk($0, top: top) }
                let rows = table.rows.map { row in row.map { walk($0, top: top) } }
                return .table(TableBlock(alignments: table.alignments, header: header, rows: rows))
            case .anchored(let id, let block):
                return .anchored(id: id, block: walk(block, top: top))
            case .embed, .code, .rule, .html, .math, .footnotes, .details, .found, .foundInEmbed:
                return block
            }
        }

        private mutating func walk(_ runs: [InlineRun], top: Int) -> [InlineRun] {
            runs.map { run in
                guard case .footnote(var mark) = run.kind else { return run }
                let key = mark.label.map(Footnotes.key(of:))
                if let key, let number = numbers[key] {
                    mark.number = number
                } else {
                    mark.number = footnotes.count + 1
                    let blocks: [Block] = if let key {
                        definitions[key].map(parse) ?? []
                    } else {
                        ReadingModel.paragraphBlocks(mark.inline ?? [])
                    }
                    if let key { numbers[key] = mark.number }
                    footnotes.append(Footnote(number: mark.number, label: mark.label, blocks: blocks, referenceBlock: top))
                }
                mark.inline = nil
                var numbered = run
                numbered.kind = .footnote(mark)
                numbered.text = String(mark.number)
                return numbered
            }
        }
    }

    // MARK: Editor

    /// A `[^label]` in the editor: a reference, or the label that opens a definition.
    struct Label: Equatable {
        let range: Range<String.Index>
        let label: String
        let isDefinition: Bool

        /// Where a click on it goes.
        var link: FootnoteLink {
            FootnoteLink(isDefinition ? .reference : .definition, label: label)
        }
    }

    /// The footnote labels in a paragraph, heading or table cell of a parsed note, outside code, links and the
    /// places `isExcluded` rules out, as comments and formulas. A backslash before one keeps it text, and so does a
    /// reference whose key isn't in `defined`.
    static func labels(in container: Markup, range: Range<String.Index>, text: String, map: SourceMap,
                       defined: Set<String>, isExcluded: (String.Index) -> Bool) -> [Label] {
        guard text[range].contains("[^") else { return [] }
        let opaque = Highlights.opaqueRanges(in: container, map: map)
        return text[range].matches(of: referencePattern).compactMap { match in
            guard !isExcluded(match.range.lowerBound), !opaque.contains(where: { $0.overlaps(match.range) }),
                  !InlineScanner.isEscaped(match.range.lowerBound, in: text) else { return nil }
            let lineStart = map.lineStart(of: match.range.lowerBound)
            let isDefinition = text[match.range.upperBound...].hasPrefix(":")
                && text[lineStart..<match.range.lowerBound].unicodeScalars.allSatisfy(containerMarks.contains)
            guard isDefinition || defined.contains(key(of: match.output.label)) else { return nil }
            return Label(range: match.range, label: String(match.output.label), isDefinition: isDefinition)
        }
    }

    /// The labels that open a definition in a parsed note, as `labels(in:…)` finds them in the editor. It looks the
    /// whole note over once, so the live preview can ask about each of its regions in turn.
    struct DefinitionLabels {
        private let note: ParsedNote
        private let comments: CommentRanges<String.Index>
        private let formulas: CommentRanges<String.Index>
        private let noteHasLabels: Bool

        init(in note: ParsedNote, comments: [Range<String.Index>]) {
            self.note = note
            self.comments = CommentRanges(ranges: comments)
            formulas = CommentRanges(ranges: note.math.map(\.range))
            noteHasLabels = note.text.contains("[^")
        }

        /// The keys of the ones in `markups`.
        func keys(in markups: [Markup]) -> [String] {
            guard noteHasLabels else { return [] }
            return markups.flatMap(keys(in:))
        }

        private func keys(in markup: Markup) -> [String] {
            switch markup {
            case is Heading, is Paragraph, is Markdown.Table.Cell:
                guard let range = markup.range.flatMap(note.map.range(of:)) else { return [] }
                let labels = Footnotes.labels(in: markup, range: range, text: note.text, map: note.map, defined: []) { index in
                    comments.holds(index) || formulas.holds(index)
                }
                return labels.map { Footnotes.key(of: $0.label) }
            default:
                guard markup.childrenHaveSourceRanges else { return [] }
                return markup.children.flatMap(keys(in:))
            }
        }
    }

    /// Where a click on a footnote label in the editor goes: the label of the footnote's definition, the last one
    /// when there are two, or the first reference to it, outside code and comments and not after a backslash. `nil`
    /// when the note has none.
    public static func target(of link: FootnoteLink, in text: String) -> NSRange? {
        let literal = LiteralText(text, detectsFrontmatter: true)
        let wanted = key(of: link.label)
        var found: Range<String.Index>?
        var lineStart = text.startIndex
        while lineStart < text.endIndex {
            let end = lineEnd(after: lineStart, in: text)
            let line = text[lineStart..<end]
            for match in line.matches(of: referencePattern) where key(of: match.output.label) == wanted
                && !literal.holds(match.range.lowerBound) && !InlineScanner.isEscaped(match.range.lowerBound, in: text) {
                let isDefinition = definitionOpening(in: line) == match.range.lowerBound
                guard isDefinition == (link.destination == .definition) else { continue }
                if link.destination == .reference { return NSRange(match.range, in: text) }
                found = match.range
            }
            guard end < text.endIndex else { break }
            lineStart = text.unicodeScalars.index(after: end)
        }
        return found.map { NSRange($0, in: text) }
    }

    nonisolated(unsafe) private static let referencePattern = /\[\^(?<label>[^\[\]\s]+)\]/
}
