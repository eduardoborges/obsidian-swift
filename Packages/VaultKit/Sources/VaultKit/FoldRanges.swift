import Foundation

/// The parts of a note that fold, as in Obsidian: a heading's section, up to the next heading of the same or a
/// higher level, the lines nested under a list item, and the body of a callout whose type ends in `+` or `-`.
///
/// Each fold keeps its first line in sight and hides the lines under it. A heading's section leaves out the blank
/// lines at its end, so a folded heading keeps its distance from the next one. Lists and headings inside quotes and
/// callouts don't fold.
public struct FoldRanges: Equatable, Sendable {
    public struct Fold: Equatable, Sendable {
        public enum Kind: Equatable, Sendable {
            case heading(level: Int)
            case listItem
            /// A callout whose type ends in `+` or `-`, which `startsFolded`.
            case callout(startsFolded: Bool)

            public var isCallout: Bool {
                if case .callout = self { true } else { false }
            }
        }

        public let kind: Kind
        /// The line that stays in sight, with its line break.
        public let header: NSRange
        /// The lines that fold away under the header, with the last one's line break.
        public let body: NSRange

        public init(kind: Kind, header: NSRange, body: NSRange) {
            self.kind = kind
            self.header = header
            self.body = body
        }

        public var isCallout: Bool { kind.isCallout }
    }

    /// Which kinds of folds to find, after Obsidian's Fold heading and Fold indent settings.
    public struct Kinds: OptionSet, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }

        public static let headings = Kinds(rawValue: 1 << 0)
        public static let lists = Kinds(rawValue: 1 << 1)
        public static let callouts = Kinds(rawValue: 1 << 2)
        public static let all: Kinds = [.headings, .lists, .callouts]

        public init(foldHeading: Bool, foldIndent: Bool) {
            self = .callouts
            if foldHeading { insert(.headings) }
            if foldIndent { insert(.lists) }
        }
    }

    /// In the order of their headers. A fold inside another comes after it.
    public let folds: [Fold]

    public init(_ text: String, kinds: Kinds = .all) {
        self.init(text as NSString, blocks: LivePreview.analyze(text).blocks, kinds: kinds)
    }

    /// The folds of `text` from its live preview's blocks, as the editor has them. For headings the blocks have
    /// to be the whole note's, since a section runs to the next heading wherever it is. Blocks that reach past the
    /// end of `text`, from an analysis of an older text, are left out.
    public init(_ text: NSString, blocks: [LivePreview.Block], kinds: Kinds = .all) {
        let blocks = blocks.filter { NSMaxRange($0.range) <= text.length }
        var folds: [Fold] = []
        // Every list item's lines, even with lists left out, to tell a heading inside an item from a section's.
        var items: [Fold] = []
        for block in blocks {
            switch block.kind {
            case .bullet, .ordered, .task:
                if let item = Self.listItem(on: block.range, in: text) {
                    items.append(item)
                }
            case .callout(_, let fold?) where kinds.contains(.callouts):
                let title = text.lineRange(for: NSRange(location: block.range.location, length: 0))
                let body = Self.trimmingBlankLines(NSRange(location: NSMaxRange(title), length: NSMaxRange(block.range) - NSMaxRange(title)), in: text)
                if body.length > 0 {
                    folds.append(Fold(kind: .callout(startsFolded: fold == .folded), header: title, body: body))
                }
            default:
                break
            }
        }
        if kinds.contains(.lists) {
            folds += items
        }
        if kinds.contains(.headings) {
            folds += Self.sections(of: blocks, outside: items, in: text).compactMap { section in
                guard section.isATX else { return nil }
                let start = NSMaxRange(section.heading)
                let body = Self.trimmingBlankLines(NSRange(location: start, length: max(section.end - start, 0)), in: text)
                return body.length > 0 ? Fold(kind: .heading(level: section.level), header: section.heading, body: body) : nil
            }
        }
        self.folds = folds.sorted { $0.header.location < $1.header.location }
    }

    /// The fold whose header is the line holding `location`.
    public func fold(onLineAt location: Int) -> Fold? {
        folds.first { NSLocationInRange(location, $0.header) }
    }

    /// The fold that starts last among those whose header or body holds `location`, which is the innermost one.
    public func innermostFold(containing location: Int) -> Fold? {
        folds.last { $0.header.location <= location && location < NSMaxRange($0.body) }
    }

    // MARK: Headings

    /// A heading outside lists, quotes and callouts, and where its section ends: at the next such heading of the
    /// same or a higher level, or at the end of the note.
    struct Section {
        let level: Int
        /// The heading's line, or both lines of a setext heading.
        let heading: NSRange
        let end: Int
        /// Only `#` headings fold, though setext headings end sections too.
        let isATX: Bool
    }

    /// The note's sections, in order, from its live preview's blocks.
    static func sections(in text: NSString, blocks: [LivePreview.Block]) -> [Section] {
        let blocks = blocks.filter { NSMaxRange($0.range) <= text.length }
        let items = blocks.compactMap { block -> Fold? in
            switch block.kind {
            case .bullet, .ordered, .task: listItem(on: block.range, in: text)
            default: nil
            }
        }
        return sections(of: blocks, outside: items, in: text)
    }

    private static func sections(of blocks: [LivePreview.Block], outside items: [Fold], in text: NSString) -> [Section] {
        let headings: [Section] = blocks.compactMap { block in
            guard case .heading(let level) = block.kind else { return nil }
            let line = block.range
            guard !items.contains(where: { NSLocationInRange(line.location, $0.body) }) else { return nil }
            let first = firstCharacter(after: line.location, limit: NSMaxRange(line), in: text)
            guard let first, first.column <= 3 else { return nil }
            if first.character == Code.hash {
                return Section(level: level, heading: line, end: text.length, isATX: true)
            }
            // A heading in a quote or on a list item's line, as in `> # A` or `- # A`, isn't a section's.
            if first.character == Code.greaterThan || isListMarker(at: first.index, limit: NSMaxRange(line), in: text) {
                return nil
            }
            return Section(level: level, heading: line, end: text.length, isATX: false)
        }

        var sections: [Section] = []
        // The headings after the one at hand that could still end a section, nearest last.
        var later: [Section] = []
        for heading in headings.reversed() {
            while let next = later.last, next.level > heading.level {
                later.removeLast()
            }
            let section = Section(level: heading.level, heading: heading.heading, end: later.last?.heading.location ?? text.length, isATX: heading.isATX)
            later.append(section)
            sections.append(section)
        }
        return sections.reversed()
    }

    // MARK: List items

    /// The fold of the list item whose first line is `line`: the lines after it indented at least as far as its
    /// text, and the blank lines between them. Nil for an item in a quote or callout, or with nothing under it.
    private static func listItem(on line: NSRange, in text: NSString) -> Fold? {
        guard let column = contentColumn(of: line, in: text) else { return nil }
        var end = NSMaxRange(line)
        var next = end
        while next < text.length {
            let following = text.lineRange(for: NSRange(location: next, length: 0))
            if let first = firstCharacter(after: following.location, limit: NSMaxRange(following), in: text) {
                guard first.column >= column else { break }
                end = NSMaxRange(following)
            }
            next = NSMaxRange(following)
        }
        let body = NSRange(location: NSMaxRange(line), length: end - NSMaxRange(line))
        return body.length > 0 ? Fold(kind: .listItem, header: line, body: body) : nil
    }

    /// The column an item's text starts at, as CommonMark counts it: past the marker and the spaces after it, or
    /// one column past the marker when more than four spaces follow it (an indented code block) or none do.
    private static func contentColumn(of line: NSRange, in text: NSString) -> Int? {
        guard let first = firstCharacter(after: line.location, limit: NSMaxRange(line), in: text) else { return nil }
        let end = lineContentEnd(line, in: text)
        var index = first.index
        if first.character == Code.dash || first.character == Code.plus || first.character == Code.star {
            index += 1
        } else {
            while index < end, index - first.index < 9, isDigit(text.character(at: index)) {
                index += 1
            }
            guard index > first.index, index < end,
                  text.character(at: index) == Code.period || text.character(at: index) == Code.parenthesis else { return nil }
            index += 1
        }
        let markerEnd = first.column + index - first.index
        var column = markerEnd
        while index < end, text.character(at: index) == Code.space || text.character(at: index) == Code.tab {
            column = advance(column, by: text.character(at: index))
            index += 1
        }
        let spacing = column - markerEnd
        return index < end && (1...4).contains(spacing) ? column : markerEnd + 1
    }

    /// Whether a list marker starts at `index`: `-`, `+` or `*`, or up to nine digits and `.` or `)`, with a space,
    /// a tab or the end of the line after it. Setext headings like `2026 plan` or `*Nota*` start otherwise.
    private static func isListMarker(at index: Int, limit: Int, in text: NSString) -> Bool {
        var end = index
        let character = text.character(at: index)
        if character == Code.dash || character == Code.plus || character == Code.star {
            end += 1
        } else {
            while end < limit, end - index < 9, isDigit(text.character(at: end)) {
                end += 1
            }
            guard end > index, end < limit,
                  text.character(at: end) == Code.period || text.character(at: end) == Code.parenthesis else { return false }
            end += 1
        }
        guard end < limit else { return true }
        let next = text.character(at: end)
        return next == Code.space || next == Code.tab || isLineBreak(next)
    }

    // MARK: Lines

    /// The first character on the line from `location` that isn't a space or a tab, with its column (a tab stops
    /// every four). Nil for a blank line.
    private static func firstCharacter(after location: Int, limit: Int, in text: NSString) -> (index: Int, column: Int, character: unichar)? {
        var column = 0
        var index = location
        while index < limit {
            let character = text.character(at: index)
            guard character == Code.space || character == Code.tab else {
                return isLineBreak(character) ? nil : (index, column, character)
            }
            column = advance(column, by: character)
            index += 1
        }
        return nil
    }

    private static func advance(_ column: Int, by character: unichar) -> Int {
        character == Code.tab ? column + 4 - column % 4 : column + 1
    }

    /// `range` without the blank lines at its end.
    private static func trimmingBlankLines(_ range: NSRange, in text: NSString) -> NSRange {
        var end = NSMaxRange(range)
        while end > range.location {
            let line = text.lineRange(for: NSRange(location: end - 1, length: 0))
            guard firstCharacter(after: max(line.location, range.location), limit: NSMaxRange(line), in: text) == nil else { break }
            end = max(line.location, range.location)
        }
        return NSRange(location: range.location, length: end - range.location)
    }

    /// Where the text of `line` ends, before its line break.
    public static func lineContentEnd(_ line: NSRange, in text: NSString) -> Int {
        var end = NSMaxRange(line)
        while end > line.location, isLineBreak(text.character(at: end - 1)) {
            end -= 1
        }
        return end
    }

    private static func isLineBreak(_ character: unichar) -> Bool {
        character == 0x0A || character == 0x0D || character == 0x2028 || character == 0x2029
    }

    private static func isDigit(_ character: unichar) -> Bool {
        character >= 0x30 && character <= 0x39
    }
}

private enum Code {
    static let space = UInt16(UInt8(ascii: " "))
    static let tab = UInt16(UInt8(ascii: "\t"))
    static let hash = UInt16(UInt8(ascii: "#"))
    static let greaterThan = UInt16(UInt8(ascii: ">"))
    static let dash = UInt16(UInt8(ascii: "-"))
    static let plus = UInt16(UInt8(ascii: "+"))
    static let star = UInt16(UInt8(ascii: "*"))
    static let period = UInt16(UInt8(ascii: "."))
    static let parenthesis = UInt16(UInt8(ascii: ")"))
}

extension FoldRanges.Fold {
    /// The live preview block that starts the fold: the heading, list item or callout on its first line, which is
    /// where the editor puts the fold's chevron. A callout inside another one starts after the outer `>`.
    public func startBlock(in blocks: [LivePreview.Block]) -> LivePreview.Block? {
        blocks.first { block in
            guard NSLocationInRange(block.range.location, header) else { return false }
            switch (block.kind, kind) {
            case (.heading, .heading), (.callout, .callout), (.bullet, .listItem), (.task, .listItem), (.ordered, .listItem): return true
            default: return false
            }
        }
    }
}
