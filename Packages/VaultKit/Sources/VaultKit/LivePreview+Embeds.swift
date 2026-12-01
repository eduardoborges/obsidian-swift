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

        /// Where the editor shows the embed of a file of `kind`.
        public enum Placement: Sendable {
            /// In place of the lines the embed has to itself.
            case block
            /// Under the text of the line the embed is in.
            case belowLine
            /// In the line, as wide as it is.
            case inline
        }

        /// On a line of its own, an embed is a block. In the middle of a line, as in `Laudo: ![[exame.pdf]]`, a
        /// file the app shows in place (a PDF, a video, audio, a note, a base or a canvas) goes under the line's
        /// text, where reading view puts it after the text before it. Obsidian's Live Preview shows it in the
        /// line too, and at full width it wraps under the text. An image stays in the line as a thumbnail, and
        /// any other file as a chip.
        public func placement(for kind: EmbedKind) -> Placement {
            if isAlone { return .block }
            switch kind {
            case .image, .other: return .inline
            case .pdf, .video, .audio, .note, .base, .canvas: return .belowLine
            }
        }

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

        /// Where the keyboard goes from the embed's selected widget, forward with → and ↓ or backward with ← and ↑.
        public enum Exit: Equatable, Sendable {
            /// To the text, with the caret here, which leaves the embed's widget showing.
            case caret(Int)
            /// To the block on the next or previous line, whose text the caret would show. The block's range.
            case block(NSRange)
            /// Nowhere, since the note starts or ends with the block.
            case none
        }

        /// Steps out of the embed's widget. Next to a block, the caret goes to the end of the line above or the
        /// start of the line below, unless that line is another block of `blocks`, which gets selected in turn,
        /// since the caret would show its text. The frontmatter counts as the start of the note, since the caret
        /// in it would open the YAML in place of the properties.
        public func exit(forward: Bool, in text: NSString, blocks: [EmbedSpan]) -> Exit {
            guard let lines else { return .caret(forward ? NSMaxRange(range) : range.location) }
            if forward {
                let next = NSMaxRange(lines)
                // The note's last line has no line break to step over.
                guard Self.isLineBreak(text.character(at: next - 1)) else { return .none }
                return blocks.first { $0.lines?.location == next }.map { .block($0.range) } ?? .caret(next)
            }
            guard lines.location > 0 else { return .none }
            if let block = blocks.first(where: { $0.lines.map(NSMaxRange) == lines.location }) {
                return .block(block.range)
            }
            let caret = caretBefore(in: text)
            if let frontmatter = Frontmatter.find(in: text as String), caret < NSRange(frontmatter.blockRange, in: text as String).upperBound {
                return .none
            }
            return .caret(caret)
        }

        /// Where text typed or pasted while the embed's widget is selected goes, so it joins neither the embed nor
        /// the line below. In a line it goes right after the embed. A block gets a new line under it, with the same
        /// indentation and quote marks, or a new item when the embed is the text of a list item.
        public func insertion(in text: NSString) -> TextEdit {
            guard let lines else {
                return TextEdit(range: NSRange(location: NSMaxRange(range), length: 0), replacement: "", caret: NSMaxRange(range))
            }
            var contentsEnd = 0
            text.getLineStart(nil, end: nil, contentsEnd: &contentsEnd, for: NSRange(location: NSMaxRange(lines) - 1, length: 0))
            let lineBreak = contentsEnd < NSMaxRange(lines)
                ? text.substring(with: NSRange(location: contentsEnd, length: NSMaxRange(lines) - contentsEnd))
                : "\n"
            let marks = text.substring(with: NSRange(location: lines.location, length: range.location - lines.location))
            let insertion = lineBreak + (LinePrefix(marks)?.continuation ?? marks)
            return TextEdit(range: NSRange(location: contentsEnd, length: 0), replacement: insertion, caret: contentsEnd + (insertion as NSString).length)
        }

        private static func isLineBreak(_ character: unichar) -> Bool {
            character == 0x0A || character == 0x0D || character == 0x2028 || character == 0x2029
        }

        /// What deleting the embed removes: a block's whole lines when nothing but indentation and quote marks
        /// come before it, so no empty line is left in the note or in a quote, and otherwise just the embed's text.
        /// A list item keeps its marker, since taking its line would leave the items nested in it without a parent.
        public func deletionRange(in text: NSString) -> NSRange {
            guard let lines else { return range }
            let before = text.substring(with: NSRange(location: lines.location, length: range.location - lines.location))
            return before.allSatisfy({ $0 == " " || $0 == "\t" || $0 == ">" }) ? lines : range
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
