import Foundation

extension LivePreview {
    /// A file shown in place of its link in the visual editor: `![[file]]` or a Markdown image `![alt](path)`.
    public struct EmbedSpan: Equatable, Sendable {
        /// The whole `![[…]]` or `![…](…)`.
        public let range: NSRange
        public let embed: Embed
        /// The lines the embed is on, line break included, when nothing else is on them but indentation and the
        /// marks of lists, tasks and quotes. Such an embed shows as a block. `nil` in the middle of a line.
        public let lines: NSRange?
        /// How deep the list item that holds the embed is nested, or `nil` outside lists. A block on a line under
        /// the item's first lines up with the item's text.
        public let listDepth: Int?

        public var isAlone: Bool { lines != nil }

        /// Where the caret goes to show the embed's text for editing: right before its closing brackets.
        public var editingCaret: Int {
            switch embed.source {
            case .wiki: NSMaxRange(range) - 2
            case .markdown: NSMaxRange(range) - 1
            }
        }

        /// Right before the embed, or at the end of the line above a block, where the caret leaves it shown.
        public func caretBefore(in text: NSString) -> Int {
            guard let lines else { return range.location }
            guard lines.location > 0 else { return 0 }
            var contentsEnd = 0
            text.getLineStart(nil, end: nil, contentsEnd: &contentsEnd, for: NSRange(location: lines.location - 1, length: 0))
            return contentsEnd
        }

        /// Right after the embed, or at the start of the line below a block, where the caret leaves it shown.
        public var caretAfter: Int {
            lines.map(NSMaxRange) ?? NSMaxRange(range)
        }

        /// What deleting the embed removes: a block's whole lines when nothing but indentation comes before it,
        /// so no empty line is left, and otherwise just the embed's text.
        public func deletionRange(in text: NSString) -> NSRange {
            guard let lines else { return range }
            let before = text.substring(with: NSRange(location: lines.location, length: range.location - lines.location))
            return before.allSatisfy({ $0 == " " || $0 == "\t" }) ? lines : range
        }

        /// The same embed `delta` characters further on, after an edit before it.
        public func offset(by delta: Int) -> EmbedSpan {
            mapRanges { NSRange(location: $0.location + delta, length: $0.length) }
        }

        func mapRanges(_ transform: (NSRange) -> NSRange) -> EmbedSpan {
            EmbedSpan(range: transform(range), embed: embed, lines: lines.map(transform), listDepth: listDepth)
        }
    }
}

extension Analyzer {
    /// The editor draws the file in place of the whole embed, so all of its text hides until the caret is inside
    /// it, or anywhere on the lines of a block.
    mutating func addEmbed(_ embed: Embed, _ range: NSRange, listDepth: Int?) {
        let lines = linesIfAlone(range)
        embeds.append(.init(range: range, embed: embed, lines: lines, listDepth: listDepth))
        hidden.append(.init(range: range, revealRange: lines ?? range, revealsAtStart: lines != nil))
    }

    /// The lines `range` is on, when nothing else is on them but indentation and the marks of lists, tasks and
    /// quotes, which the editor hides.
    private func linesIfAlone(_ range: NSRange) -> NSRange? {
        let lines = nsText.lineRange(for: range)
        let before = NSRange(location: lines.location, length: range.location - lines.location)
        guard EmbedPatterns.containerMarks.firstMatch(in: text, options: .anchored, range: before)?.range == before else {
            return nil
        }
        var contentsEnd = 0
        nsText.getLineStart(nil, end: nil, contentsEnd: &contentsEnd, for: NSRange(location: NSMaxRange(range), length: 0))
        let after = nsText.substring(with: NSRange(location: NSMaxRange(range), length: max(contentsEnd - NSMaxRange(range), 0)))
        return after.allSatisfy { $0 == " " || $0 == "\t" } ? lines : nil
    }
}

/// The list items of a note in the order the parse visits them, which puts each one after the item that holds it.
/// Asked about places from the top of the note down, it walks the list once, so a note with thousands of items
/// and embeds costs no more than reading it.
struct ListNesting {
    private var items: [(range: NSRange, depth: Int)] = []
    private var next = 0
    /// The items open at the last place asked about, outermost first.
    private var open: [(range: NSRange, depth: Int)] = []

    mutating func add(_ range: NSRange, depth: Int) {
        items.append((range, depth))
    }

    /// How deep the innermost item that holds `location` is nested, or `nil` outside lists. Each call has to ask
    /// about a place at or after the one before.
    mutating func depth(at location: Int) -> Int? {
        while next < items.count, items[next].range.location <= location {
            open.removeAll { NSMaxRange($0.range) <= items[next].range.location }
            open.append(items[next])
            next += 1
        }
        open.removeAll { NSMaxRange($0.range) <= location }
        return open.last?.depth
    }
}

private enum EmbedPatterns {
    /// Indentation, quote marks, list bullets and numbers and task boxes, in any order. A bullet, number or box
    /// needs a space after it, or it's text.
    static let containerMarks = try! NSRegularExpression(pattern: "(?:[ \t>]|(?:[-*+]|\\d{1,9}[.)]|\\[[ xX]\\])(?=[ \t]))*")
}
