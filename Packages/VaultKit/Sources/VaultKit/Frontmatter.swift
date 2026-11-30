import Foundation

/// The YAML block between `---` fences at the very top of a note.
public struct Frontmatter: Equatable, Sendable {
    /// From the opening fence through the closing fence and its line break.
    public let blockRange: Range<String.Index>
    public let yamlRange: Range<String.Index>
    /// How many lines the block spans, fences included.
    public let lineCount: Int

    public static func find(in text: String) -> Frontmatter? {
        // Walks line by line and stops early: this runs on every Enter, and most notes have no frontmatter.
        guard text.hasPrefix("---") else { return nil }
        var opening: Substring?
        var lineStart = text.startIndex
        var lineCount = 0

        while true {
            let lineEnd = text[lineStart...].firstIndex(where: \.isLineBreak) ?? text.endIndex
            let line = text[lineStart..<lineEnd]
            lineCount += 1

            if let opening {
                if isFence(line) {
                    let blockEnd = lineEnd < text.endIndex ? text.index(after: lineEnd) : lineEnd
                    let yamlStart = opening.endIndex < text.endIndex ? text.index(after: opening.endIndex) : opening.endIndex
                    return Frontmatter(
                        blockRange: text.startIndex..<blockEnd,
                        yamlRange: yamlStart..<max(yamlStart, line.startIndex),
                        lineCount: lineCount
                    )
                }
            } else {
                guard isFence(line) else { return nil }
                opening = line
            }

            guard lineEnd < text.endIndex else { return nil }
            lineStart = text.index(after: lineEnd)
        }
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

public struct FrontmatterProperty: Equatable, Sendable {
    public let key: String
    public let values: [String]
}

extension Frontmatter {
    /// The properties Obsidian shows above a note. Covers the YAML shapes Obsidian writes:
    /// `key: value`, `key: [a, b]`, and `key:` followed by `- item` lines.
    public static func properties(in text: String) -> [FrontmatterProperty] {
        guard let frontmatter = find(in: text) else { return [] }
        var properties: [FrontmatterProperty] = []

        for line in text[frontmatter.yamlRange].split(whereSeparator: \.isLineBreak) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("- "), let last = properties.popLast() {
                properties.append(FrontmatterProperty(key: last.key, values: last.values + [unquoted(trimmed.dropFirst(2))]))
                continue
            }
            guard line.first?.isWhitespace == false, let colon = line.firstIndex(of: ":") else { continue }

            let key = line[..<colon].trimmingCharacters(in: .whitespaces)
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            let values: [String] = if value.isEmpty {
                []
            } else if value.hasPrefix("["), value.hasSuffix("]") {
                value.dropFirst().dropLast().split(separator: ",").map { unquoted($0) }.filter { !$0.isEmpty }
            } else {
                [unquoted(value[...])]
            }
            properties.append(FrontmatterProperty(key: key, values: values))
        }
        return properties
    }

    private static func unquoted(_ value: Substring) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        for quote in ["\"", "'"] where trimmed.count >= 2 && trimmed.hasPrefix(quote) && trimmed.hasSuffix(quote) {
            return String(trimmed.dropFirst().dropLast())
        }
        return trimmed
    }
}
