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
        let valueStart: Int
        let valueEnd: Int
    }

    init(_ text: String) throws(JSONObjectTextError) {
        guard (try? JSONSerialization.jsonObject(with: Data(text.utf8))) is [String: Any] else { throw .notAnObject }
        self.text = text
    }

    /// Replaces the key's value, or adds the key after the last one.
    mutating func set(_ key: String, to value: JSONValue) {
        var bytes = Array(text.utf8)
        let (members, objectStart, objectEnd) = Self.scan(bytes)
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
            let colon = String(decoding: bytes[Self.skipString(bytes, from: first.keyStart)..<first.valueStart], as: UTF8.self)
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
    mutating func remove(_ key: String) {
        var bytes = Array(text.utf8)
        while true {
            let (members, objectStart, objectEnd) = Self.scan(bytes)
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

    /// The top-level members, and where the object starts and ends. Expects valid JSON, which `init` checked.
    private static func scan(_ bytes: [UInt8]) -> (members: [Member], start: Int, end: Int) {
        var position = skipWhitespace(bytes, from: 0)
        let start = position
        position += 1
        var members: [Member] = []
        while true {
            position = skipWhitespace(bytes, from: position)
            if bytes[position] == UInt8(ascii: "}") { break }
            if bytes[position] == UInt8(ascii: ",") {
                position += 1
                continue
            }
            let keyStart = position
            let keyEnd = skipString(bytes, from: position)
            let key = (try? JSONDecoder().decode(String.self, from: Data(bytes[keyStart..<keyEnd]))) ?? ""
            position = skipWhitespace(bytes, from: keyEnd) + 1
            let valueStart = skipWhitespace(bytes, from: position)
            let valueEnd = skipValue(bytes, from: valueStart)
            members.append(Member(key: key, keyStart: keyStart, valueStart: valueStart, valueEnd: valueEnd))
            position = valueEnd
        }
        return (members, start, position + 1)
    }

    private static let whitespace: Set<UInt8> = [0x20, 0x09, 0x0A, 0x0D]
    /// What ends a number, `true`, `false` or `null`.
    private static let scalarEnds: Set<UInt8> = whitespace.union(Array(",}]".utf8))

    private static func skipWhitespace(_ bytes: [UInt8], from start: Int) -> Int {
        var position = start
        while position < bytes.count, whitespace.contains(bytes[position]) {
            position += 1
        }
        return position
    }

    /// From an opening quote to just past its closing quote.
    private static func skipString(_ bytes: [UInt8], from start: Int) -> Int {
        var position = start + 1
        while bytes[position] != UInt8(ascii: "\"") {
            position += bytes[position] == UInt8(ascii: "\\") ? 2 : 1
        }
        return position + 1
    }

    private static func skipValue(_ bytes: [UInt8], from start: Int) -> Int {
        switch bytes[start] {
        case UInt8(ascii: "\""):
            return skipString(bytes, from: start)
        case UInt8(ascii: "{"), UInt8(ascii: "["):
            var depth = 0
            var position = start
            repeat {
                switch bytes[position] {
                case UInt8(ascii: "\""):
                    position = skipString(bytes, from: position)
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
