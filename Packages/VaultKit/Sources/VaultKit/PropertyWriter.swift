import Foundation
import Yams

/// A change the properties panel makes to one property.
public enum PropertyEdit: Equatable, Sendable {
    /// Sets the value, adding the key last when the note doesn't have it.
    case set(String, BaseValue)
    /// Adds the key with no value, unless the note has it already.
    case add(String)
    case remove(String)
    /// Gives the property another name and keeps its value, unless the note has a property by that name already.
    case rename(String, to: String)
    /// Adds an item at the end of the property's list.
    case addItem(String, BaseValue)
    /// Takes out the list item at that index, as the panel counts them: a single value is item 0.
    case removeItem(String, at: Int)
}

/// Changes one property in a note's frontmatter. Only that property's lines change, so comments, key order
/// and quoting elsewhere stay as they were, and Obsidian reads the rest of the note exactly as before. A
/// frontmatter written as JSON is the exception: like Obsidian, the first change writes it as YAML.
public enum PropertyWriter {
    /// `.null` keeps the key with no value, which is how Obsidian leaves a property you clear. `type` is the
    /// property's type, if the caller knows it. It tells a day from a time at local midnight.
    public static func setting(_ key: String, to value: BaseValue, in text: String, as type: PropertyType? = nil) -> String {
        let text = writingJSONAsYAML(text)
        let newline = text.contains("\r\n") ? "\r\n" : "\n"

        guard let frontmatter = Frontmatter.find(in: text) else {
            let block = ["---"] + lines(key: YAMLText.string(key), value: value, comment: nil) + ["---"]
            return block.joined(separator: newline) + newline + text
        }

        guard let found = locate(key, in: text, frontmatter: frontmatter) else {
            // A new property goes last, right before the closing fence.
            let added = lines(key: YAMLText.string(key), value: value, comment: nil).joined(separator: newline) + newline
            let end = frontmatter.yamlRange.upperBound
            return String(text[..<end]) + added + String(text[end...])
        }

        let replacement = zoned(value, replacing: found.keyLine, as: type)
            ?? lines(key: found.keyLine.keyText, value: value, comment: found.keyLine.comment).joined(separator: newline)
        return String(text[..<found.span.lowerBound]) + replacement + String(text[found.span.upperBound...])
    }

    /// The key's line with `value` in the zone the old value was written in, when both are dates and the old one has a
    /// zone, like `2026-09-02T14:30:00Z`. Written in local time, the note would name another instant in another zone.
    /// Local midnight is a day unless `type` is `.dateTime`, and a day has no zone to keep. Written as a time in the
    /// old zone, it could fall on the day before or after when read in another zone.
    private static func zoned(_ value: BaseValue, replacing keyLine: KeyLine, as type: PropertyType?) -> String? {
        guard case .date(let date) = value, type == .dateTime || !BaseDates.isMidnight(date),
              let zone = BaseDates.zone(of: keyLine.value.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))),
              let written = BaseDates.format(date, inZone: zone) else { return nil }
        return "\(keyLine.keyText): \(written)" + (keyLine.comment.map { " " + $0 } ?? "")
    }

    /// Takes the property out, with its value's lines. The fences stay, even around nothing.
    public static func removing(_ key: String, in text: String) -> String {
        let text = writingJSONAsYAML(text)
        guard let frontmatter = Frontmatter.find(in: text), let found = locate(key, in: text, frontmatter: frontmatter) else {
            return text
        }
        var end = found.span.upperBound
        if end < frontmatter.yamlRange.upperBound {
            // The line break after the last line goes too. `\r\n` is one `Character`.
            end = text.index(after: end)
        }
        return String(text[..<found.span.lowerBound]) + String(text[end...])
    }

    /// Changes only the key on its line, so the value, its comment and the property's place stay.
    public static func renaming(_ key: String, to newKey: String, in text: String) -> String {
        let text = writingJSONAsYAML(text)
        guard newKey != key, !newKey.isEmpty, let frontmatter = Frontmatter.find(in: text),
              locate(newKey, in: text, frontmatter: frontmatter) == nil,
              let found = locate(key, in: text, frontmatter: frontmatter) else { return text }
        let keyEnd = text.index(found.span.lowerBound, offsetBy: found.keyLine.keyText.count)
        return String(text[..<found.span.lowerBound]) + YAMLText.string(newKey) + String(text[keyEnd...])
    }

    public static func applying(_ edit: PropertyEdit, to text: String) -> String {
        switch edit {
        case .set(let key, let value):
            return setting(key, to: value, in: text)
        case .add(let key):
            let yaml = writingJSONAsYAML(text)
            if let frontmatter = Frontmatter.find(in: yaml), locate(key, in: yaml, frontmatter: frontmatter) != nil {
                return text
            }
            return setting(key, to: .null, in: text)
        case .remove(let key):
            return removing(key, in: text)
        case .rename(let key, let newKey):
            return renaming(key, to: newKey, in: text)
        case .addItem(let key, let item):
            return addingItem(item, to: key, in: text)
        case .removeItem(let key, let index):
            return removingItem(at: index, from: key, in: text)
        }
    }

    // MARK: List items

    /// Adds `item` at the end of the property's list. Only the new item's line changes, so the other items keep
    /// their quotes and comments, and a flow list like `[a, b]` stays one. A single value becomes the first item.
    public static func addingItem(_ item: BaseValue, to key: String, in text: String) -> String {
        let text = writingJSONAsYAML(text)
        let items = Self.items(of: NoteProperties.read(text)[key]?.value ?? .null)
        let edited = editingYAML(in: text) { lines throws(YAMLLines.Unsupported) in
            guard let entry = lines.root[key] else { return nil }
            let column = entry.column + lines.listIndent
            switch entry.value {
            case .sequence(let sequence):
                return [lines.inserting([lines.itemLine(YAMLText.scalar(item), column: sequence.column)], after: sequence.lastLine)]
            case .inline(let inline) where inline.kind == .flowSequence:
                return [try lines.appending([YAMLText.flowScalar(item)], toFlowList: inline)]
            case .inline(let inline) where [.plain, .singleQuoted, .doubleQuoted].contains(inline.kind)
                && inline.line == entry.line && inline.lastLine == entry.line && !items.isEmpty:
                // The value moves under the key as written, and a comment after it stays on the key's line.
                let first = lines.itemLine(String(lines.text[inline.range]), column: column)
                return [
                    YAMLLines.Edit(range: entry.colonEnd..<inline.range.upperBound, replacement: ""),
                    lines.inserting([first, lines.itemLine(YAMLText.scalar(item), column: column)], after: entry.line),
                ]
            default:
                return lines.filling(entry, with: [lines.itemLine(YAMLText.scalar(item), column: column)])
            }
        }
        if let edited, holds(items + [writtenValue(of: item)], key, in: edited) { return edited }
        return setting(key, to: .list(items + [item]), in: text)
    }

    /// Takes out the list item at `index`, and only that item's lines.
    public static func removingItem(at index: Int, from key: String, in text: String) -> String {
        let text = writingJSONAsYAML(text)
        guard let value = NoteProperties.read(text)[key]?.value else { return text }
        var items = Self.items(of: value)
        guard items.indices.contains(index) else { return text }
        items.remove(at: index)
        let edited = editingYAML(in: text) { lines throws(YAMLLines.Unsupported) in
            switch lines.root[key]?.value {
            case .sequence(let sequence) where sequence.items.indices.contains(index):
                [try lines.removing(sequence.items[index])]
            case .inline(let inline) where inline.kind == .flowSequence:
                [try lines.removing([index], fromFlowList: inline)]
            default:
                nil
            }
        }
        if let edited, holds(items, key, in: edited) { return edited }
        return setting(key, to: items.isEmpty ? .null : .list(items), in: text)
    }

    /// A property's items as the panel shows them: a list's, one single value, or none.
    private static func items(of value: BaseValue) -> [BaseValue] {
        switch value {
        case .null: []
        case .list(let items): items
        default: [value]
        }
    }

    /// Whether the note reads back with exactly `items` in the property. When a line-by-line edit doesn't, the
    /// whole list is written instead.
    private static func holds(_ items: [BaseValue], _ key: String, in text: String) -> Bool {
        NoteProperties.read(text)[key].map { Self.items(of: $0.value) == items } ?? false
    }

    /// `item` as the note reads it back once written.
    private static func writtenValue(of item: BaseValue) -> BaseValue {
        NoteProperties.read(yaml: "v: " + YAMLText.scalar(item))["v"]?.value ?? item
    }

    /// Edits the frontmatter's YAML line by line and puts it back between the fences. Nil when there is no
    /// frontmatter, or when `edits` gives nil or can't follow the YAML.
    private static func editingYAML(
        in text: String, _ edits: (YAMLLines) throws(YAMLLines.Unsupported) -> [YAMLLines.Edit]?
    ) -> String? {
        guard let frontmatter = Frontmatter.find(in: text),
              let lines = try? YAMLLines(String(text[frontmatter.yamlRange])),
              let changes = try? edits(lines),
              let yaml = try? lines.applying(changes) else { return nil }
        return String(text[..<frontmatter.yamlRange.lowerBound]) + yaml + String(text[frontmatter.yamlRange.upperBound...])
    }

    /// The edit as one change to the note's text, for the editor to apply as a single undo step: the frontmatter
    /// block replaced, or a new one put at the start. Nil when the edit changes nothing. `caret` moves with the
    /// text after the block.
    public static func textEdit(for edit: PropertyEdit, in text: String, caret: Int? = nil) -> TextEdit? {
        let edited = applying(edit, to: text)
        guard edited != text, let newBlock = Frontmatter.find(in: edited)?.blockRange else { return nil }
        let oldBlock = Frontmatter.find(in: text)?.blockRange ?? text.startIndex..<text.startIndex
        let oldRange = NSRange(oldBlock, in: text)
        let replacement = String(edited[newBlock])
        let delta = (replacement as NSString).length - oldRange.length
        let movedCaret = caret.map { $0 >= NSMaxRange(oldRange) ? $0 + delta : min($0, NSMaxRange(oldRange) + delta) }
        guard edited[newBlock.upperBound...] == text[oldBlock.upperBound...] else {
            // Every edit here leaves the body alone. If one ever doesn't, it replaces the whole text, so nothing is lost.
            return TextEdit(range: NSRange(location: 0, length: (text as NSString).length), replacement: edited, caret: movedCaret)
        }
        return TextEdit(range: oldRange, replacement: replacement, caret: movedCaret)
    }

    /// The key's line through the last line of its value, without the line break after it.
    private struct Located {
        let keyLine: KeyLine
        let span: Range<String.Index>
    }

    private static func locate(_ key: String, in text: String, frontmatter: Frontmatter) -> Located? {
        let lineRanges = lineRanges(in: text, within: frontmatter.yamlRange)
        guard let index = lineRanges.firstIndex(where: { KeyLine(text[$0])?.key == key }),
              let keyLine = KeyLine(text[lineRanges[index]]) else { return nil }

        // The old value can go on below the key: indented lines (a block list, a multi-line string, a
        // nested map) or `- item` lines at the key's own indent. Blank lines and comments count only between them.
        var last = index
        for next in lineRanges.indices.dropFirst(index + 1) {
            let line = text[lineRanges[next]]
            if line.allSatisfy(\.isWhitespace) || line.first == "#" { continue }
            let isIndented = line.first == " " || line.first == "\t"
            guard isIndented || (keyLine.value.isEmpty && isSequenceItem(line)) else { break }
            last = next
        }
        return Located(keyLine: keyLine, span: lineRanges[index].lowerBound..<lineRanges[last].upperBound)
    }

    /// A frontmatter written as one `{…}` map has no key lines to change, so it's written as YAML first, one
    /// line per property in the same order. A map, or a list that holds one, stays `{…}` on its key's line.
    static func writingJSONAsYAML(_ text: String) -> String {
        guard let frontmatter = Frontmatter.find(in: text),
              text[frontmatter.yamlRange].drop(while: \.isWhitespace).first == "{",
              let entries = try? YAMLLoader.loadMapping(String(text[frontmatter.yamlRange])) else { return text }
        let newline = text.contains("\r\n") ? "\r\n" : "\n"
        let yaml = entries.flatMap { entry in
            let key = YAMLText.string(entry.key)
            let value = BaseValue(plainYAML: entry.value)
            return value.nestsCollections ? ["\(key): \(YAMLText.flow(entry.node))"] : lines(key: key, value: value, comment: nil)
        }
        let block = yaml.map { $0 + newline }.joined()
        return String(text[..<frontmatter.yamlRange.lowerBound]) + block + String(text[frontmatter.yamlRange.upperBound...])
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
    /// A node on one line, `{…}` and `[…]` style, as Yams read it: text in double quotes, and numbers, booleans,
    /// dates and nulls as written.
    static func flow(_ node: Node) -> String {
        switch node {
        case .scalar(let scalar):
            node.tag.rawValue == Tag.Name.str.rawValue ? quoted(scalar.string) : scalar.string
        case .sequence(let sequence):
            "[" + sequence.map(flow).joined(separator: ", ") + "]"
        case .mapping(let mapping):
            "{" + mapping.map { flow($0.key) + ": " + flow($0.value) }.joined(separator: ", ") + "}"
        case .alias:
            "null"
        }
    }

    /// Like `scalar`, but quoted where a comma or a bracket would end the item inside `[…]`.
    static func flowScalar(_ value: BaseValue) -> String {
        let text = scalar(value)
        return text.first != "\"" && text.contains(where: { ",[]{}".contains($0) }) ? quoted(value.text) : text
    }

    static func scalar(_ value: BaseValue) -> String {
        switch value {
        case .null: "null"
        case .bool(let bool): bool ? "true" : "false"
        case .number(let number): self.number(number)
        case .date(let date): BaseDates.format(date, BaseDates.isMidnight(date) ? "YYYY-MM-DD" : "YYYY-MM-DDTHH:mm:ss")
        case .link(let link): quoted(link.wikiText)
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
