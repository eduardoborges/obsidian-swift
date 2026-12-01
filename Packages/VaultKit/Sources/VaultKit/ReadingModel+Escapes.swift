import Markdown

/// cmark drops the backslash of `\#tag` and `\[[Note]]` before the text reaches the inline builder, which would then
/// find a tag or a link there. The source still has it, so the builder compares each text with where it came from.
extension ReadingModel {
    /// The text the parser read, for the inline builder several calls below `blocks(for:strictLineBreaks:)`.
    @TaskLocal static var parsedSource: SourceMap?

    /// Where the characters a backslash escaped are in `text`'s string, by UTF-8 offset. Empty without a source.
    static func escapedOffsets(in text: Markdown.Text) -> [Int] {
        guard let map = parsedSource, let range = text.range.flatMap(map.range(of:)) else { return [] }
        let source = map.text[range]
        guard source.contains("\\") else { return [] }
        return escapedOffsets(in: text.string, source: source)
    }

    /// Walks `text` and its `source` side by side. A backslash before ASCII punctuation is gone from the text, and an
    /// entity like `&amp;` is one character there. Anything else that differs stops the walk.
    static func escapedOffsets(in text: String, source: Substring) -> [Int] {
        let target = text.unicodeScalars
        let original = source.unicodeScalars
        var offsets: [Int] = []
        var textIndex = target.startIndex
        var sourceIndex = original.startIndex
        while textIndex < target.endIndex, sourceIndex < original.endIndex {
            let scalar = original[sourceIndex]
            let next = original.index(after: sourceIndex)
            if scalar == "\\", next < original.endIndex, original[next].isASCII, original[next].properties.isPunctuationOrSymbol,
               target[textIndex] == original[next] {
                offsets.append(text.utf8.distance(from: text.utf8.startIndex, to: textIndex))
                sourceIndex = original.index(after: next)
                textIndex = target.index(after: textIndex)
            } else if scalar == "&", let end = original[sourceIndex...].prefix(40).firstIndex(of: ";"),
                      !target[textIndex...].starts(with: original[sourceIndex...end]) {
                // An entity cmark decoded. One it didn't know stays as written and matches below.
                sourceIndex = original.index(after: end)
                textIndex = target.index(after: textIndex)
            } else if scalar == target[textIndex] {
                sourceIndex = next
                textIndex = target.index(after: textIndex)
            } else {
                break
            }
        }
        return offsets
    }
}

/// cmark also drops the backslash of `\==`, `\^[` and `\[^1]`, which would then make a highlight or a footnote. The
/// inline builder swaps each escaped `=`, `^`, `[` or `]` for a stand-in from Unicode's private use area, which
/// `Highlights` and `Footnotes` pass over, and `ReadingModel.runs(in:)` swaps them back once those are done.
enum EscapedMarks {
    private static let marks: Set<Unicode.Scalar> = ["=", "^", "[", "]"]
    /// Far from the private use characters formulas travel in (see `MathMarkup`).
    private static let base: UInt32 = 0xF0000

    /// `text` with the marks at the `escaped` places swapped for their stand-ins.
    static func hiding(_ text: Substring, escaped: [String.Index]) -> String {
        let scalars = text.unicodeScalars
        let hidden = Set(escaped.filter { text.startIndex <= $0 && $0 < text.endIndex && marks.contains(scalars[$0]) })
        guard !hidden.isEmpty else { return String(text) }
        var result = String.UnicodeScalarView()
        for index in scalars.indices {
            let scalar = scalars[index]
            result.append(hidden.contains(index) ? Unicode.Scalar(base + scalar.value)! : scalar)
        }
        return String(result)
    }

    /// The runs with the marks back, inline footnotes' text included.
    static func restoring(_ runs: [InlineRun]) -> [InlineRun] {
        runs.map { run in
            var run = run
            run.text = restoring(run.text)
            if case .footnote(var mark) = run.kind, let inline = mark.inline {
                mark.inline = restoring(inline)
                run.kind = .footnote(mark)
            }
            return run
        }
    }

    private static func restoring(_ text: String) -> String {
        guard text.unicodeScalars.contains(where: isStandIn) else { return text }
        return String(String.UnicodeScalarView(text.unicodeScalars.map { isStandIn($0) ? Unicode.Scalar($0.value - base)! : $0 }))
    }

    private static func isStandIn(_ scalar: Unicode.Scalar) -> Bool {
        scalar.value >= base && Unicode.Scalar(scalar.value - base).map(marks.contains) == true
    }
}

private extension Unicode.Scalar.Properties {
    /// ASCII punctuation as CommonMark counts it, which takes in symbols like `#`, `$` and `|`.
    var isPunctuationOrSymbol: Bool {
        switch generalCategory {
        case .connectorPunctuation, .dashPunctuation, .openPunctuation, .closePunctuation, .initialPunctuation,
             .finalPunctuation, .otherPunctuation, .mathSymbol, .currencySymbol, .modifierSymbol, .otherSymbol:
            true
        default:
            false
        }
    }
}
