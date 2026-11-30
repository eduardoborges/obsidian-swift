import Foundation

/// How formulas get through reading view's parse. Each one turns into characters from Unicode's private use area,
/// which cmark reads as plain letters and which carry the TeX, so it comes back whole in the runs and blocks:
/// `$…$` and `$$…$$` as a run, a `$$` block as a fenced code block whose info string holds the TeX.
enum MathMarkup {
    static let inlineStart: Unicode.Scalar = "\u{E000}"
    static let displayStart: Unicode.Scalar = "\u{E001}"
    static let end: Unicode.Scalar = "\u{E002}"
    static let blockInfo: Unicode.Scalar = "\u{E003}"
    /// An ASCII character moves up to here, out of reach of Markdown's syntax.
    private static let asciiBase: UInt32 = 0xE100
    /// A line break inside a formula, which the parse turns into a soft break.
    static let lineBreak = encoded("\n")

    /// The note's body as reading view parses it: without its comments, as `Comments.removing` leaves it, and with
    /// each formula carried in private use characters. Lines keep their numbers.
    static func readingText(_ body: String, math: [MathSpan], comments: [Range<String.Index>]) -> String {
        guard !math.isEmpty else { return Comments.removing(comments, from: body) }
        let scalars = body.unicodeScalars
        var output = String.UnicodeScalarView()
        var written = 0
        var cursor = scalars.startIndex
        var movedComments: [Range<Int>] = []
        var nextComment = 0
        // Comments and formulas never overlap, so each comment sits between two formulas and moves by as much as
        // the formulas before it changed the length.
        func copy(upTo end: String.Index) {
            while nextComment < comments.count, comments[nextComment].upperBound <= end {
                let comment = comments[nextComment]
                let start = written + body.utf8.distance(from: cursor, to: comment.lowerBound)
                movedComments.append(start..<(start + body.utf8.distance(from: comment.lowerBound, to: comment.upperBound)))
                nextComment += 1
            }
            let piece = scalars[cursor..<end]
            output.append(contentsOf: piece)
            written += body.utf8.distance(from: cursor, to: end)
            cursor = end
        }
        for span in math {
            copy(upTo: span.range.lowerBound)
            let placeholder = span.kind == .block
                ? blockPlaceholder(for: span, in: scalars)
                : MathScanner.replacement(for: span, in: scalars, replace: placeholder(for:line:into:))
            output.append(contentsOf: placeholder)
            written += String(placeholder).utf8.count
            cursor = span.range.upperBound
        }
        copy(upTo: scalars.endIndex)

        let text = String(output)
        let utf8 = text.utf8
        let ranges = movedComments.map { utf8.index(utf8.startIndex, offsetBy: $0.lowerBound)..<utf8.index(utf8.startIndex, offsetBy: $0.upperBound) }
        return ranges.isEmpty ? text : Comments.removing(ranges, from: text)
    }

    /// A line of a formula's placeholder in a run, which opens with a mark for inline or displayed math, carries its
    /// TeX, and closes with `end`.
    private static func placeholder(for span: MathSpan, line: Substring.UnicodeScalarView, into output: inout String.UnicodeScalarView) {
        let isFirst = line.startIndex == span.range.lowerBound
        let isLast = line.endIndex == span.range.upperBound
        let delimiter = span.kind == .display ? 2 : 1
        var content = line[...]
        if isFirst {
            output.append(span.kind == .display ? displayStart : inlineStart)
            content = content.dropFirst(delimiter)
        }
        if isLast {
            content = content.dropLast(delimiter)
        }
        output.append(contentsOf: encoded(String(content)))
        if isLast {
            output.append(end)
        }
    }

    /// A block's placeholder: a fence with the whole TeX in its info string, an empty line for each line the block
    /// runs over, and the closing fence on its last. Every line after the first starts with the first line's
    /// indentation and quote marks, so the fence stays in its quote, callout or list item even where the block's
    /// lines left those out.
    private static func blockPlaceholder(for span: MathSpan, in scalars: String.UnicodeScalarView) -> String.UnicodeScalarView {
        var output = "~~~".unicodeScalars
        output.append(blockInfo)
        output.append(contentsOf: encoded(span.source))
        let indent = MathScanner.containerIndent(before: span.range.lowerBound, in: scalars)
        var index = span.range.lowerBound
        while let lineBreak = scalars[index..<span.range.upperBound].firstIndex(where: MathScanner.isLineBreak) {
            index = MathScanner.lineBreakEnd(at: lineBreak, in: scalars, limit: span.range.upperBound)
            output.append(contentsOf: scalars[lineBreak..<index])
            output.append(contentsOf: indent)
        }
        if span.isClosed {
            output.append(contentsOf: "~~~".unicodeScalars)
        }
        return output
    }

    // MARK: Reading the parse

    enum Part: Equatable {
        case text(Range<String.Index>)
        case math(source: String, isDisplay: Bool)
    }

    /// Text that the parse handed over, split into plain text and formulas.
    static func parts(of text: String) -> [Part] {
        let scalars = text.unicodeScalars
        guard scalars.contains(where: isStart) else { return [.text(text.startIndex..<text.endIndex)] }
        var parts: [Part] = []
        var cursor = scalars.startIndex
        var index = scalars.startIndex
        while index < scalars.endIndex {
            guard isStart(scalars[index]), let close = scalars[index...].firstIndex(of: end) else {
                index = scalars.index(after: index)
                continue
            }
            if cursor < index { parts.append(.text(cursor..<index)) }
            let source = decoded(scalars[scalars.index(after: index)..<close])
            parts.append(.math(source: source, isDisplay: scalars[index] == displayStart))
            index = scalars.index(after: close)
            cursor = index
        }
        if cursor < scalars.endIndex { parts.append(.text(cursor..<scalars.endIndex)) }
        return parts
    }

    /// Whether `text` opens a formula it doesn't close, as before a soft break inside one.
    static func isOpen(_ text: String) -> Bool {
        guard let start = text.unicodeScalars.lastIndex(where: isStart) else { return false }
        return !text.unicodeScalars[start...].contains(end)
    }

    /// The text with each formula written back with its dollar signs, for places that show text only.
    static func restoringSource(_ text: String) -> String {
        let parts = parts(of: text)
        guard parts.contains(where: { if case .math = $0 { true } else { false } }) else { return text }
        return parts.map { part in
            switch part {
            case .text(let range): String(text[range])
            case .math(let source, let isDisplay): isDisplay ? "$$\(source)$$" : "$\(source)$"
            }
        }.joined()
    }

    /// The TeX of a block, from the info string of the fence that stands for it.
    static func blockSource(info: String?) -> String? {
        guard let info, info.unicodeScalars.first == blockInfo else { return nil }
        return decoded(info.unicodeScalars.dropFirst())
    }

    private static func isStart(_ scalar: Unicode.Scalar) -> Bool {
        scalar == inlineStart || scalar == displayStart
    }

    static func encoded(_ text: String) -> String.UnicodeScalarView {
        var output = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            output.append(scalar.isASCII ? Unicode.Scalar(asciiBase + scalar.value)! : scalar)
        }
        return output
    }

    private static func decoded(_ scalars: Substring.UnicodeScalarView) -> String {
        var output = String.UnicodeScalarView()
        for scalar in scalars {
            if (asciiBase..<asciiBase + 0x80).contains(scalar.value) {
                output.append(Unicode.Scalar(scalar.value - asciiBase)!)
            } else {
                output.append(scalar)
            }
        }
        return String(output)
    }
}
