import Foundation

extension LivePreview {
    /// A formula the editor draws in place of its TeX while the caret is elsewhere.
    public struct MathSpan: Equatable, Sendable {
        /// The whole formula, dollar signs included.
        public let range: NSRange
        public let source: String
        /// `$$…$$` or a `$$` block, which MathJax draws displayed.
        public let isDisplay: Bool
        /// The lines the formula has to itself, line break included: a `$$` block, or `$$…$$` with nothing else on
        /// its lines but indentation and the marks of lists and quotes. Such a formula shows as a block. `nil` in a
        /// line of text, where it shows in the line.
        public let lines: NSRange?
        /// How many `$` open it.
        let opening: Int

        public var isAlone: Bool { lines != nil }

        /// Where the caret goes to show the TeX for editing: right after the dollar signs that open it.
        public var editingCaret: Int {
            range.location + opening
        }

        /// Steps out of the formula's widget, to the text next to it. Next to a block, that's the end of the line
        /// above or the start of the line below. The frontmatter counts as the start of the note.
        public func exit(forward: Bool, in text: NSString) -> EmbedSpan.Exit {
            guard let lines else { return .caret(forward ? NSMaxRange(range) : range.location) }
            if forward {
                let next = NSMaxRange(lines)
                // The note's last line has no line break to step over.
                guard next > 0, next <= text.length, Self.isLineBreak(text.character(at: next - 1)) else { return .none }
                return .caret(next)
            }
            guard lines.location > 0 else { return .none }
            var contentsEnd = 0
            text.getLineStart(nil, end: nil, contentsEnd: &contentsEnd, for: NSRange(location: lines.location - 1, length: 0))
            if let frontmatter = Frontmatter.find(in: text as String), contentsEnd < NSRange(frontmatter.blockRange, in: text as String).upperBound {
                return .none
            }
            return .caret(contentsEnd)
        }

        /// Where text typed or pasted while the widget is selected goes: right after a formula in a line, or on a
        /// new line under a block.
        public func insertion(in text: NSString) -> TextEdit {
            guard let lines else {
                return TextEdit(range: NSRange(location: NSMaxRange(range), length: 0), replacement: "", caret: NSMaxRange(range))
            }
            var contentsEnd = 0
            text.getLineStart(nil, end: nil, contentsEnd: &contentsEnd, for: NSRange(location: NSMaxRange(lines) - 1, length: 0))
            let lineBreak = contentsEnd < NSMaxRange(lines)
                ? text.substring(with: NSRange(location: contentsEnd, length: NSMaxRange(lines) - contentsEnd))
                : "\n"
            return TextEdit(range: NSRange(location: contentsEnd, length: 0), replacement: lineBreak, caret: contentsEnd + (lineBreak as NSString).length)
        }

        /// What deleting the formula removes: a block's whole lines when nothing but indentation comes before it,
        /// so no empty line is left, and otherwise just the formula.
        public func deletionRange(in text: NSString) -> NSRange {
            guard let lines else { return range }
            let before = text.substring(with: NSRange(location: lines.location, length: range.location - lines.location))
            return before.allSatisfy({ $0 == " " || $0 == "\t" }) ? lines : range
        }

        /// The same formula `delta` characters further on, after an edit before it.
        public func offset(by delta: Int) -> MathSpan {
            mapRanges { NSRange(location: $0.location + delta, length: $0.length) }
        }

        func mapRanges(_ transform: (NSRange) -> NSRange) -> MathSpan {
            MathSpan(range: transform(range), source: source, isDisplay: isDisplay, lines: lines.map(transform), opening: opening)
        }

        private static func isLineBreak(_ character: unichar) -> Bool {
            character == 0x0A || character == 0x0D || character == 0x2028 || character == 0x2029
        }
    }
}

extension Analyzer {
    /// A formula hides whole while the caret is elsewhere, and the editor draws it there. A block's first line
    /// stays, at the height of the drawing, and the lines under it fold away, as for a code block the editor draws.
    mutating func addMath(_ spans: [VaultKit.MathSpan]) {
        // A table the editor draws as a grid shows the TeX in its cells.
        let grids = blocks.filter { block in
            if case .table = block.kind { block.markerRange.length > 0 } else { false }
        }.map(\.range)
        for span in spans {
            let range = NSRange(span.range, in: text)
            guard !grids.contains(where: { NSLocationInRange(range.location, $0) }) else { continue }
            // An empty formula has nothing to draw, so its dollar signs stay visible.
            guard !span.source.allSatisfy(\.isWhitespace) else { continue }
            let opening = text.unicodeScalars[span.range].prefix { $0 == "$" }.count
            let lines = span.kind == .block ? nsText.lineRange(for: range) : span.kind == .display ? linesIfAlone(range) : nil
            math.append(LivePreview.MathSpan(range: range, source: span.source, isDisplay: span.isDisplay, lines: lines, opening: opening))

            guard let lines else {
                mathHidden.append(.init(range: range, revealRange: range, revealsAtStart: false))
                continue
            }
            // On the note's last line, or in a block nothing closes, the caret at the end is still in it.
            var contentsEnd = 0
            nsText.getLineStart(nil, end: nil, contentsEnd: &contentsEnd, for: NSRange(location: NSMaxRange(lines) - 1, length: 0))
            let revealsAtEnd = contentsEnd == NSMaxRange(lines) || !span.isClosed
            let firstLine = nsText.lineRange(for: NSRange(location: range.location, length: 0))
            mathHidden.append(.init(
                range: NSRange(location: range.location, length: NSMaxRange(firstLine) - range.location),
                revealRange: lines, revealsAtStart: true, revealsAtEnd: revealsAtEnd
            ))
            let rest = NSRange(location: NSMaxRange(firstLine), length: NSMaxRange(lines) - NSMaxRange(firstLine))
            if rest.length > 0 {
                mathHidden.append(.init(range: rest, revealRange: lines, revealsAtStart: true, revealsAtEnd: revealsAtEnd, foldsLines: true))
            }
        }
    }

    /// The lines `range` is on, when nothing else is on them but indentation and the marks of lists, tasks and
    /// quotes, which the editor hides.
    private func linesIfAlone(_ range: NSRange) -> NSRange? {
        let lines = nsText.lineRange(for: range)
        let before = NSRange(location: lines.location, length: range.location - lines.location)
        guard MathPatterns.containerMarks.firstMatch(in: text, options: .anchored, range: before)?.range == before else {
            return nil
        }
        var contentsEnd = 0
        nsText.getLineStart(nil, end: nil, contentsEnd: &contentsEnd, for: NSRange(location: NSMaxRange(range), length: 0))
        let after = nsText.substring(with: NSRange(location: NSMaxRange(range), length: max(contentsEnd - NSMaxRange(range), 0)))
        return after.allSatisfy { $0 == " " || $0 == "\t" } ? lines : nil
    }
}

private enum MathPatterns {
    /// Indentation, quote marks, list bullets and numbers and task boxes, in any order.
    static let containerMarks = try! NSRegularExpression(pattern: "(?:[ \t>]|(?:[-*+]|\\d{1,9}[.)]|\\[[ xX]\\])(?=[ \t]))*")
}
