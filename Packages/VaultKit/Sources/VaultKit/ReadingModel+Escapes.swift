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
