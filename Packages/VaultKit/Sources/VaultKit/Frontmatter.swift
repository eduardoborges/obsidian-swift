import Foundation

/// The YAML block between `---` fences at the very top of a note.
public struct Frontmatter: Equatable, Sendable {
    /// From the opening fence through the closing fence and its line break.
    public let blockRange: Range<String.Index>
    public let yamlRange: Range<String.Index>
    /// How many lines the block spans, fences included.
    public let lineCount: Int

    public static func find(in text: String) -> Frontmatter? {
        var lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isLineBreak)[...]
        guard let opening = lines.popFirst(), isFence(opening) else { return nil }

        var lineCount = 1
        for line in lines {
            lineCount += 1
            guard isFence(line) else { continue }

            let blockEnd = line.endIndex < text.endIndex ? text.index(after: line.endIndex) : line.endIndex
            let yamlStart = opening.endIndex < text.endIndex ? text.index(after: opening.endIndex) : opening.endIndex
            return Frontmatter(
                blockRange: text.startIndex..<blockEnd,
                yamlRange: yamlStart..<max(yamlStart, line.startIndex),
                lineCount: lineCount
            )
        }
        return nil
    }

    public static func body(of text: String) -> Substring {
        guard let frontmatter = find(in: text) else { return text[...] }
        return text[frontmatter.blockRange.upperBound...]
    }

    private static func isFence(_ line: Substring) -> Bool {
        line.trimmingCharacters(in: .whitespaces) == "---"
    }
}

extension Character {
    /// The line endings CommonMark recognizes: LF, CR and CRLF (a single `Character` in Swift).
    var isLineBreak: Bool {
        self == "\n" || self == "\r\n" || self == "\r"
    }
}
