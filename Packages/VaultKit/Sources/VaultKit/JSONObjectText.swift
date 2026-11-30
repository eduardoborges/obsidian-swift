import Foundation

/// A value this app writes into a settings file.
enum JSONValue: Equatable, Sendable {
    case bool(Bool)
    case string(String)
    case strings([String])
}

/// Why a settings file can't be changed. The file stays as it was.
public enum JSONObjectTextError: Error, Equatable, LocalizedError {
    /// The file isn't valid JSON, or holds something other than an object.
    case notAnObject

    public var errorDescription: String? {
        "The settings file isn't a JSON object, so it was left as it is."
    }
}

/// The text of a JSON object, changed one top-level key at a time. The other keys, their order, the
/// whitespace and the escapes stay as written, so a file Obsidian wrote only changes where a value does.
/// New text follows `JSON.stringify(value, null, 2)`, which is how Obsidian writes its settings.
struct JSONObjectText {
    private(set) var text: String

    /// One `"key": value` pair of the top-level object, as byte offsets into the UTF-8 text.
    private struct Member {
        let key: String
        let keyStart: Int
        let keyEnd: Int
        let valueStart: Int
        let valueEnd: Int
    }

    /// The scan must accept the same bytes as `JSONSerialization`. That parser also reads UTF-16 and skips a
    /// byte order mark, which the scan doesn't, so `init` refuses text like that instead of walking past its end.
    init(_ text: String) throws(JSONObjectTextError) {
        let bytes = Array(text.utf8)
        guard Self.scan(bytes) != nil, (try? JSONSerialization.jsonObject(with: Data(bytes))) is [String: Any] else {
            throw .notAnObject
        }
        self.text = text
    }

    /// Replaces the key's value, or adds the key after the last one.
    mutating func set(_ key: String, to value: JSONValue) throws(JSONObjectTextError) {
        var bytes = Array(text.utf8)
        let (members, objectStart, objectEnd) = try Self.layout(of: bytes)
        // JSON.parse keeps a repeated key's last value, so that's the one to change.
        if let member = members.last(where: { $0.key == key }) {
            let indent = Self.lineIndent(before: member.keyStart, in: bytes)
            let unit = Self.indentUnit(members: members, in: bytes)
            bytes.replaceSubrange(member.valueStart..<member.valueEnd, with: Self.encode(value, indent: indent, unit: unit).utf8)
        } else if let last = members.last {
            let first = members[0]
            let isOneLine = !bytes[objectStart..<first.keyStart].contains(0x0A)
            // The first key's indentation and the spacing around its colon.
            let indent = Self.lineIndent(before: first.keyStart, in: bytes)
            let colon = String(decoding: bytes[first.keyEnd..<first.valueStart], as: UTF8.self)
            let unit = Self.indentUnit(members: members, in: bytes)
            // On one line, as in `{"a": 1}`, the new key follows with a space.
            let gap = isOneLine ? " " : Self.newline(in: bytes) + indent
            let member = "," + gap + Self.quoted(key) + colon + Self.encode(value, indent: indent, unit: unit)
            bytes.insert(contentsOf: member.utf8, at: last.valueEnd)
        } else {
            let object = "{\n  " + Self.quoted(key) + ": " + Self.encode(value, indent: "  ", unit: "  ") + "\n}"
            bytes.replaceSubrange(objectStart..<objectEnd, with: object.utf8)
        }
        text = String(decoding: bytes, as: UTF8.self)
    }

    /// Takes the key and its value out, with the comma that went with them. A repeated key goes every time.
    mutating func remove(_ key: String) throws(JSONObjectTextError) {
        var bytes = Array(text.utf8)
        while true {
            let (members, objectStart, objectEnd) = try Self.layout(of: bytes)
            guard let index = members.lastIndex(where: { $0.key == key }) else { break }
            if members.count == 1 {
                bytes.replaceSubrange(objectStart..<objectEnd, with: "{}".utf8)
            } else if index + 1 < members.count {
                bytes.removeSubrange(members[index].keyStart..<members[index + 1].keyStart)
            } else {
                bytes.removeSubrange(members[index - 1].valueEnd..<members[index].valueEnd)
            }
        }
        text = String(decoding: bytes, as: UTF8.self)
    }

    // MARK: Writing values

    /// `indent` is the whitespace before the key's line, and `unit` one level of indentation.
    private static func encode(_ value: JSONValue, indent: String, unit: String) -> String {
        switch value {
        case .bool(let bool):
            return bool ? "true" : "false"
        case .string(let string):
            return quoted(string)
        case .strings(let strings):
            guard !strings.isEmpty else { return "[]" }
            let items = strings.map { indent + unit + quoted($0) }.joined(separator: ",\n")
            return "[\n" + items + "\n" + indent + "]"
        }
    }

    /// Escapes like `JSON.stringify`: quotes, backslashes and control characters, but not `/` or non-ASCII text.
    static func quoted(_ string: String) -> String {
        var quoted = "\""
        for scalar in string.unicodeScalars {
            switch scalar {
            case "\"": quoted += "\\\""
            case "\\": quoted += "\\\\"
            case "\u{08}": quoted += "\\b"
            case "\u{0C}": quoted += "\\f"
            case "\n": quoted += "\\n"
            case "\r": quoted += "\\r"
            case "\t": quoted += "\\t"
            case let scalar where scalar.value < 0x20:
                quoted += String(format: "\\u%04x", scalar.value)
            default:
                quoted.unicodeScalars.append(scalar)
            }
        }
        return quoted + "\""
    }

    // MARK: Reading the layout

    /// `init` checked the text, and each change keeps it an object, so this only throws on a bug.
    private static func layout(of bytes: [UInt8]) throws(JSONObjectTextError) -> (members: [Member], start: Int, end: Int) {
        guard let layout = scan(bytes) else { throw .notAnObject }
        return layout
    }

    /// The top-level members, and where the object starts and ends. Nil unless the text is one object with
    /// whitespace around it. It only skips over values, so `JSONSerialization` checks those.
    private static func scan(_ bytes: [UInt8]) -> (members: [Member], start: Int, end: Int)? {
        let start = skipWhitespace(bytes, from: 0)
        guard byte(at: start, in: bytes) == UInt8(ascii: "{") else { return nil }
        var members: [Member] = []
        var position = skipWhitespace(bytes, from: start + 1)
        while byte(at: position, in: bytes) != UInt8(ascii: "}") {
            if !members.isEmpty {
                guard byte(at: position, in: bytes) == UInt8(ascii: ",") else { return nil }
                position = skipWhitespace(bytes, from: position + 1)
            }
            let keyStart = position
            guard byte(at: keyStart, in: bytes) == UInt8(ascii: "\""), let keyEnd = skipString(bytes, from: keyStart) else { return nil }
            let colon = skipWhitespace(bytes, from: keyEnd)
            guard byte(at: colon, in: bytes) == UInt8(ascii: ":") else { return nil }
            let valueStart = skipWhitespace(bytes, from: colon + 1)
            guard let valueEnd = skipValue(bytes, from: valueStart) else { return nil }
            let key = (try? JSONDecoder().decode(String.self, from: Data(bytes[keyStart..<keyEnd]))) ?? ""
            members.append(Member(key: key, keyStart: keyStart, keyEnd: keyEnd, valueStart: valueStart, valueEnd: valueEnd))
            position = skipWhitespace(bytes, from: valueEnd)
        }
        let end = position + 1
        guard skipWhitespace(bytes, from: end) == bytes.count else { return nil }
        return (members, start, end)
    }

    private static let whitespace: Set<UInt8> = [0x20, 0x09, 0x0A, 0x0D]
    /// What ends a number, `true`, `false` or `null`.
    private static let scalarEnds: Set<UInt8> = whitespace.union(Array(",}]".utf8))

    /// Nil past the end of the text.
    private static func byte(at position: Int, in bytes: [UInt8]) -> UInt8? {
        position < bytes.count ? bytes[position] : nil
    }

    private static func skipWhitespace(_ bytes: [UInt8], from start: Int) -> Int {
        var position = start
        while position < bytes.count, whitespace.contains(bytes[position]) {
            position += 1
        }
        return position
    }

    /// From an opening quote to just past its closing quote. Nil when the string doesn't close.
    private static func skipString(_ bytes: [UInt8], from start: Int) -> Int? {
        var position = start + 1
        while position < bytes.count {
            switch bytes[position] {
            case UInt8(ascii: "\""): return position + 1
            case UInt8(ascii: "\\"): position += 2
            default: position += 1
            }
        }
        return nil
    }

    /// Nil when the value doesn't end before the text does.
    private static func skipValue(_ bytes: [UInt8], from start: Int) -> Int? {
        switch byte(at: start, in: bytes) {
        case nil:
            return nil
        case UInt8(ascii: "\""):
            return skipString(bytes, from: start)
        case UInt8(ascii: "{"), UInt8(ascii: "["):
            var depth = 0
            var position = start
            repeat {
                switch byte(at: position, in: bytes) {
                case nil:
                    return nil
                case UInt8(ascii: "\""):
                    guard let end = skipString(bytes, from: position) else { return nil }
                    position = end
                    continue
                case UInt8(ascii: "{"), UInt8(ascii: "["): depth += 1
                case UInt8(ascii: "}"), UInt8(ascii: "]"): depth -= 1
                default: break
                }
                position += 1
            } while depth > 0
            return position
        default:
            var position = start
            while position < bytes.count, !scalarEnds.contains(bytes[position]) {
                position += 1
            }
            return position
        }
    }

    /// The spaces or tabs between the start of the line and `position`.
    private static func lineIndent(before position: Int, in bytes: [UInt8]) -> String {
        var start = position
        while start > 0, bytes[start - 1] == 0x20 || bytes[start - 1] == 0x09 {
            start -= 1
        }
        guard start == 0 || bytes[start - 1] == 0x0A || bytes[start - 1] == 0x0D else { return "" }
        return String(decoding: bytes[start..<position], as: UTF8.self)
    }

    /// One level of indentation: what the first key sits at, or Obsidian's two spaces.
    private static func indentUnit(members: [Member], in bytes: [UInt8]) -> String {
        let indent = members.first.map { lineIndent(before: $0.keyStart, in: bytes) } ?? ""
        return indent.isEmpty ? "  " : indent
    }

    /// `\r\n` when the file uses it, `\n` otherwise.
    private static func newline(in bytes: [UInt8]) -> String {
        bytes.firstIndex(of: 0x0A).map { $0 > 0 && bytes[$0 - 1] == 0x0D } == true ? "\r\n" : "\n"
    }
}
