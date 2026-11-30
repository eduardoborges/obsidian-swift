import Foundation

/// A JSON value that remembers the order of an object's keys and how each number was written, so a canvas
/// can be written back unchanged. `JSONSerialization` loses both.
enum OrderedJSON: Equatable, Sendable {
    case object(JSONObject)
    case array([OrderedJSON])
    case string(String)
    /// A string with a lone surrogate, which a Swift string can't hold: the text between its quotes as
    /// written, and the string with U+FFFD in its place. Writing it back keeps the escape, as Obsidian does.
    case unpairedString(literal: String, value: String)
    /// The number as the file writes it, such as `-120` or `1.5e3`.
    case number(String)
    case bool(Bool)
    case null

    static func int(_ value: Int) -> OrderedJSON {
        .number(String(value))
    }

    var string: String? {
        switch self {
        case .string(let string), .unpairedString(_, let string): string
        default: nil
        }
    }

    var object: JSONObject? {
        if case .object(let object) = self { object } else { nil }
    }

    var array: [OrderedJSON]? {
        if case .array(let array) = self { array } else { nil }
    }

    var number: Double? {
        if case .number(let literal) = self { Double(literal) } else { nil }
    }
}

/// A JSON object's members in the order the file lists them.
struct JSONObject: Equatable, Sendable {
    struct Member: Equatable, Sendable {
        let key: String
        var value: OrderedJSON
    }

    private(set) var members: [Member] = []

    init() {}

    /// The members as a file lists them. A repeated key keeps its first place and takes the last value, as
    /// in JavaScript. Takes linear time, where setting each key in turn would search the keys before it.
    init(listing members: [Member]) {
        // Keys by their UTF-8 bytes, which match when their scalars do (see `index(of:)`).
        var places: [[UInt8]: Int] = [:]
        for member in members {
            let bytes = Array(member.key.utf8)
            if let place = places[bytes] {
                self.members[place].value = member.value
            } else {
                places[bytes] = self.members.count
                self.members.append(member)
            }
        }
    }

    var isEmpty: Bool { members.isEmpty }

    /// Setting a key that exists keeps its place. A new key goes last, and `nil` removes the key.
    subscript(key: String) -> OrderedJSON? {
        get { index(of: key).map { members[$0].value } }
        set {
            switch (index(of: key), newValue) {
            case (let index?, let value?): members[index].value = value
            case (let index?, nil): members.remove(at: index)
            case (nil, let value?): members.append(Member(key: key, value: value))
            case (nil, nil): break
            }
        }
    }

    /// Adds a key that the object doesn't have right after `anchor`, or last when `anchor` isn't there either.
    mutating func insert(_ key: String, _ value: OrderedJSON, after anchor: String) {
        guard index(of: key) == nil else {
            self[key] = value
            return
        }
        let place = index(of: anchor).map { $0 + 1 } ?? members.count
        members.insert(Member(key: key, value: value), at: place)
    }

    /// The one of `keys` the object lists last, or `""` when it has none of them.
    func lastKey(among keys: [String]) -> String {
        keys.compactMap { key in index(of: key).map { (key, $0) } }.max { $0.1 < $1.1 }?.0 ?? ""
    }

    /// Compares keys scalar by scalar, as JavaScript does. Swift's `==` would take `é` and `e` with a
    /// combining accent for the same key and drop one of them.
    private func index(of key: String) -> Int? {
        members.firstIndex { $0.key.unicodeScalars.elementsEqual(key.unicodeScalars) }
    }
}

// MARK: - Writing

extension OrderedJSON {
    /// The text Obsidian writes for this value. Obsidian 1.15 saves a canvas with its own formatter rather
    /// than `JSON.stringify(data, null, "\t")`: a string, number or boolean, and an array or object holding
    /// only those, go on one line without spaces. Anything else opens a block, one tab deeper per level. A
    /// `null` counts as a block value, as `typeof null` is `"object"` there. Lines end in `\n`, the last one
    /// without it.
    var obsidianText: String {
        lines.joined(separator: "\n")
    }

    private var lines: [String] {
        switch self {
        case .array(let items) where !items.allSatisfy(\.isScalar):
            Self.block(open: "[", close: "]", items.map(\.lines))
        case .object(let object) where !object.members.allSatisfy(\.value.isScalar):
            Self.block(open: "{", close: "}", object.members.map { member in
                var lines = member.value.lines
                lines[0] = Self.quoted(member.key) + ":" + lines[0]
                return lines
            })
        default:
            [compactText]
        }
    }

    private var isScalar: Bool {
        switch self {
        case .string, .unpairedString, .number, .bool: true
        case .object, .array, .null: false
        }
    }

    private static func block(open: String, close: String, _ entries: [[String]]) -> [String] {
        var lines = [open]
        for (index, entry) in entries.enumerated() {
            for (lineIndex, line) in entry.enumerated() {
                let needsComma = lineIndex == entry.count - 1 && index < entries.count - 1
                lines.append("\t" + line + (needsComma ? "," : ""))
            }
        }
        lines.append(close)
        return lines
    }

    /// What `JSON.stringify` writes without indentation.
    private var compactText: String {
        switch self {
        case .object(let object):
            "{" + object.members.map { Self.quoted($0.key) + ":" + $0.value.compactText }.joined(separator: ",") + "}"
        case .array(let items):
            "[" + items.map(\.compactText).joined(separator: ",") + "]"
        case .string(let string): Self.quoted(string)
        case .unpairedString(let literal, _): "\"" + literal + "\""
        case .number(let literal): literal
        case .bool(let bool): bool ? "true" : "false"
        case .null: "null"
        }
    }

    /// Escapes as `JSON.stringify` does: quotes, backslashes and control characters. Slashes and anything
    /// outside ASCII stay as they are.
    static func quoted(_ string: String) -> String {
        var result = "\""
        for scalar in string.unicodeScalars {
            switch scalar {
            case "\"": result += "\\\""
            case "\\": result += "\\\\"
            case "\u{08}": result += "\\b"
            case "\u{0C}": result += "\\f"
            case "\n": result += "\\n"
            case "\r": result += "\\r"
            case "\t": result += "\\t"
            case _ where scalar.value < 0x20:
                let hex = String(scalar.value, radix: 16)
                result += "\\u" + String(repeating: "0", count: 4 - hex.count) + hex
            default:
                result.unicodeScalars.append(scalar)
            }
        }
        return result + "\""
    }
}
