import Foundation

/// Sets one property in a note's frontmatter. Only that property's lines change, so comments, key order
/// and quoting elsewhere stay as they were, and Obsidian reads the rest of the note exactly as before.
public enum PropertyWriter {
    /// `.null` keeps the key with no value, which is how Obsidian leaves a property you clear.
    public static func setting(_ key: String, to value: BaseValue, in text: String) -> String {
        let newline = text.contains("\r\n") ? "\r\n" : "\n"

        guard let frontmatter = Frontmatter.find(in: text) else {
            let block = ["---"] + lines(key: YAMLText.string(key), value: value, comment: nil) + ["---"]
            return block.joined(separator: newline) + newline + text
        }

        let lineRanges = lineRanges(in: text, within: frontmatter.yamlRange)
        guard let index = lineRanges.firstIndex(where: { KeyLine(text[$0])?.key == key }),
              let keyLine = KeyLine(text[lineRanges[index]]) else {
            // A new property goes last, right before the closing fence.
            let added = lines(key: YAMLText.string(key), value: value, comment: nil).joined(separator: newline) + newline
            let end = frontmatter.yamlRange.upperBound
            return String(text[..<end]) + added + String(text[end...])
        }

        // The old value can go on below the key: indented lines (a block list, a multi-line string, a
        // nested map) or `- item` lines at the key's own indent. Blank lines count only between them.
        var last = index
        for next in lineRanges.indices.dropFirst(index + 1) {
            let line = text[lineRanges[next]]
            if line.allSatisfy(\.isWhitespace) { continue }
            let isIndented = line.first == " " || line.first == "\t"
            guard isIndented || (keyLine.value.isEmpty && isSequenceItem(line)) else { break }
            last = next
        }

        let replacement = lines(key: keyLine.keyText, value: value, comment: keyLine.comment).joined(separator: newline)
        let span = lineRanges[index].lowerBound..<lineRanges[last].upperBound
        return String(text[..<span.lowerBound]) + replacement + String(text[span.upperBound...])
    }

    /// The lines Obsidian would write: `key: value`, or a block list with two-space indents.
    private static func lines(key: String, value: BaseValue, comment: String?) -> [String] {
        let suffix = comment.map { " " + $0 } ?? ""
        switch value {
        case .null:
            return ["\(key):\(suffix)"]
        case .list(let items) where !items.isEmpty:
            return ["\(key):\(suffix)"] + items.map { "  - " + YAMLText.scalar($0) }
        default:
            return ["\(key): \(YAMLText.scalar(value))\(suffix)"]
        }
    }

    /// Each line inside `range`, without its line break.
    private static func lineRanges(in text: String, within range: Range<String.Index>) -> [Range<String.Index>] {
        var ranges: [Range<String.Index>] = []
        var start = range.lowerBound
        while start < range.upperBound {
            let end = text[start..<range.upperBound].firstIndex(where: \.isLineBreak) ?? range.upperBound
            ranges.append(start..<end)
            start = end < range.upperBound ? text.index(after: end) : end
        }
        return ranges
    }

    private static func isSequenceItem(_ line: Substring) -> Bool {
        line.first == "-" && (line.count == 1 || line.dropFirst().first?.isWhitespace == true)
    }
}

/// A top-level `key: value` line in the frontmatter, split into its parts.
private struct KeyLine {
    let key: String
    /// The key as written, quotes included, so a rewrite keeps its style.
    let keyText: String
    /// The value on the key's own line, empty when the value is on the lines below.
    let value: Substring
    /// A trailing `# comment`, kept when the value changes.
    let comment: String?

    init?(_ line: Substring) {
        guard let first = line.first, !first.isWhitespace, first != "#" else { return nil }
        if first == "-", line.count == 1 || line.dropFirst().first?.isWhitespace == true { return nil }

        let colon: Substring.Index
        if first == "\"" || first == "'" {
            guard let (key, end) = Self.quoted(line), line[end...].drop(while: \.isWhitespace).first == ":" else { return nil }
            self.key = key
            colon = line[end...].firstIndex(of: ":")!
        } else {
            // The colon that ends a key is followed by a space or the end of the line, so `a:b` stays one key.
            guard let found = line.indices.first(where: { index in
                line[index] == ":" && (line.index(after: index) == line.endIndex || line[line.index(after: index)].isWhitespace)
            }) else { return nil }
            key = line[..<found].trimmingCharacters(in: .whitespaces)
            colon = found
        }
        keyText = String(line[..<colon])

        let rest = line[line.index(after: colon)...]
        let commentStart = Self.commentStart(in: rest)
        value = rest[..<(commentStart ?? rest.endIndex)].trimmingCharacters(in: .whitespaces)[...]
        comment = commentStart.map { rest[$0...].trimmingCharacters(in: .whitespaces) }
    }

    /// A quoted key and the index right after its closing quote.
    private static func quoted(_ line: Substring) -> (String, Substring.Index)? {
        let quote = line.first!
        var key = ""
        var index = line.index(after: line.startIndex)
        while index < line.endIndex {
            let character = line[index]
            let next = line.index(after: index)
            if quote == "\"", character == "\\", next < line.endIndex {
                key.append(line[next])
                index = line.index(after: next)
            } else if character == quote {
                // Inside single quotes, `''` is one quote.
                if quote == "'", next < line.endIndex, line[next] == "'" {
                    key.append("'")
                    index = line.index(after: next)
                } else {
                    return (key, next)
                }
            } else {
                key.append(character)
                index = next
            }
        }
        return nil
    }

    /// Where a `#` comment starts: after whitespace and outside quotes.
    private static func commentStart(in rest: Substring) -> Substring.Index? {
        var quote: Character?
        var previous: Character = " "
        for index in rest.indices {
            let character = rest[index]
            if let open = quote {
                if character == open { quote = nil }
            } else if character == "\"" || character == "'", previous.isWhitespace {
                quote = character
            } else if character == "#", previous.isWhitespace {
                return index
            }
            previous = character
        }
        return nil
    }
}

/// How values are written in YAML so that both Obsidian and Yams read them back as the same value.
enum YAMLText {
    static func scalar(_ value: BaseValue) -> String {
        switch value {
        case .null: "null"
        case .bool(let bool): bool ? "true" : "false"
        case .number(let number): self.number(number)
        case .date(let date): BaseDates.format(date, BaseDates.isMidnight(date) ? "YYYY-MM-DD" : "YYYY-MM-DDTHH:mm:ss")
        case .link(let target): quoted("[[\(target)]]")
        case .string(let string): self.string(string)
        case .list(let items): "[" + items.map(scalar).joined(separator: ", ") + "]"
        default: string(value.text)
        }
    }

    /// Whole numbers without `.0`, and never in exponent form, which some YAML readers take as text.
    static func number(_ number: Double) -> String {
        if number == number.rounded(), abs(number) < 1e15 {
            return String(Int64(number))
        }
        return number.formatted(.number.precision(.fractionLength(0...15)).grouping(.never).locale(Locale(identifier: "en_US_POSIX")))
    }

    /// Plain when YAML would read it back as this same text, quoted otherwise.
    static func string(_ string: String) -> String {
        isPlain(string) ? string : quoted(string)
    }

    static func quoted(_ string: String) -> String {
        var output = "\""
        for scalar in string.unicodeScalars {
            switch scalar {
            case "\\": output += "\\\\"
            case "\"": output += "\\\""
            case "\n": output += "\\n"
            case "\r": output += "\\r"
            case "\t": output += "\\t"
            case _ where scalar.properties.generalCategory == .control:
                output += String(format: "\\u%04X", scalar.value)
            default:
                output.unicodeScalars.append(scalar)
            }
        }
        return output + "\""
    }

    static func isPlain(_ string: String) -> Bool {
        guard let first = string.first, let last = string.last,
              !first.isWhitespace, !last.isWhitespace,
              !"-?:,[]{}#&*!|>'\"%@`".contains(first),
              !string.contains(": "), !string.contains(" #"), last != ":",
              !string.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) else { return false }

        // Words YAML reads as booleans or null, under either YAML 1.1 (Yams) or 1.2 (Obsidian).
        let reserved: Set = ["true", "false", "yes", "no", "on", "off", "y", "n", "null", "~", ".inf", "+.inf", "-.inf", ".nan", "<<", "="]
        if reserved.contains(string.lowercased()) { return false }

        // Anything shaped like a number, a date or a time (`450`, `+.5`, `0x1F`, `2026-11-29`, `10:30`).
        let numeric = CharacterSet(charactersIn: "0123456789abcdefABCDEFxXoO._:+- ")
        let unsigned = first == "+" ? string.dropFirst() : Substring(string)
        let startsLikeNumber = unsigned.first?.isNumber == true || (unsigned.first == "." && unsigned.dropFirst().first?.isNumber == true)
        return !(startsLikeNumber && string.unicodeScalars.allSatisfy(numeric.contains))
    }
}
