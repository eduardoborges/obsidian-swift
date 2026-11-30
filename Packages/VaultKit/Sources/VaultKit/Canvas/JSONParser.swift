import Foundation

public struct JSONParseError: Error, Equatable, Sendable, CustomStringConvertible {
    public let message: String
    public let line: Int
    public let column: Int

    public var description: String {
        "\(message) at line \(line), column \(column)"
    }
}

/// Reads JSON as `JSON.parse` does, keeping key order and number literals in an `OrderedJSON`.
struct JSONParser {
    /// Canvas files nest a few levels deep. The limit keeps a hostile file from overflowing the stack.
    static let maximumDepth = 128

    private let bytes: [UInt8]
    private var index = 0
    private var depth = 0
    /// Whether the string read last held a lone surrogate.
    private var replacedLoneSurrogate = false

    static func parse(_ text: String) throws(JSONParseError) -> OrderedJSON {
        var parser = JSONParser(bytes: Array(text.utf8))
        parser.skipByteOrderMark()
        parser.skipWhitespace()
        let value = try parser.value()
        parser.skipWhitespace()
        guard parser.index == parser.bytes.count else {
            throw parser.error("Unexpected text after the end of the JSON")
        }
        return value
    }

    private init(bytes: [UInt8]) {
        self.bytes = bytes
    }

    private var current: UInt8? {
        index < bytes.count ? bytes[index] : nil
    }

    private mutating func value() throws(JSONParseError) -> OrderedJSON {
        guard let byte = current else { throw error("Unexpected end of the JSON") }
        switch byte {
        case UInt8(ascii: "{"): return .object(try object())
        case UInt8(ascii: "["): return .array(try array())
        case UInt8(ascii: "\""): return try stringValue()
        case UInt8(ascii: "t"): try literal("true"); return .bool(true)
        case UInt8(ascii: "f"): try literal("false"); return .bool(false)
        case UInt8(ascii: "n"): try literal("null"); return .null
        case UInt8(ascii: "-"), UInt8(ascii: "0")...UInt8(ascii: "9"): return .number(try number())
        default: throw error("Unexpected character")
        }
    }

    private mutating func object() throws(JSONParseError) -> JSONObject {
        try enterContainer()
        defer { depth -= 1 }
        index += 1
        var members: [JSONObject.Member] = []
        skipWhitespace()
        if current == UInt8(ascii: "}") {
            index += 1
            return JSONObject()
        }
        while true {
            skipWhitespace()
            guard current == UInt8(ascii: "\"") else { throw error("Expected a key in quotes") }
            let key = try string()
            skipWhitespace()
            try expect(":")
            skipWhitespace()
            members.append(JSONObject.Member(key: key, value: try value()))
            skipWhitespace()
            if current == UInt8(ascii: ",") {
                index += 1
            } else {
                try expect("}")
                return JSONObject(listing: members)
            }
        }
    }

    private mutating func array() throws(JSONParseError) -> [OrderedJSON] {
        try enterContainer()
        defer { depth -= 1 }
        index += 1
        var items: [OrderedJSON] = []
        skipWhitespace()
        if current == UInt8(ascii: "]") {
            index += 1
            return items
        }
        while true {
            skipWhitespace()
            items.append(try value())
            skipWhitespace()
            if current == UInt8(ascii: ",") {
                index += 1
            } else {
                try expect("]")
                return items
            }
        }
    }

    private mutating func enterContainer() throws(JSONParseError) {
        depth += 1
        guard depth <= Self.maximumDepth else { throw error("The JSON nests too deeply") }
    }

    /// Keeps the literal of a string with a lone surrogate, so the escape isn't lost when it's written back.
    private mutating func stringValue() throws(JSONParseError) -> OrderedJSON {
        let start = index + 1
        let value = try string()
        guard replacedLoneSurrogate else { return .string(value) }
        return .unpairedString(literal: String(decoding: bytes[start..<index - 1], as: UTF8.self), value: value)
    }

    private mutating func string() throws(JSONParseError) -> String {
        index += 1
        replacedLoneSurrogate = false
        var utf8: [UInt8] = []
        while let byte = current {
            switch byte {
            case UInt8(ascii: "\""):
                index += 1
                return String(decoding: utf8, as: UTF8.self)
            case UInt8(ascii: "\\"):
                index += 1
                try escape(into: &utf8)
            case ..<0x20:
                throw error("Unescaped control character in a string")
            default:
                utf8.append(byte)
                index += 1
            }
        }
        throw error("Unterminated string")
    }

    private mutating func escape(into utf8: inout [UInt8]) throws(JSONParseError) {
        guard let byte = current else { throw error("Unterminated string") }
        index += 1
        let simple: Character? = switch byte {
        case UInt8(ascii: "\""): "\""
        case UInt8(ascii: "\\"): "\\"
        case UInt8(ascii: "/"): "/"
        case UInt8(ascii: "b"): "\u{08}"
        case UInt8(ascii: "f"): "\u{0C}"
        case UInt8(ascii: "n"): "\n"
        case UInt8(ascii: "r"): "\r"
        case UInt8(ascii: "t"): "\t"
        default: nil
        }
        if let simple {
            utf8.append(contentsOf: simple.utf8)
            return
        }
        guard byte == UInt8(ascii: "u") else {
            index -= 1
            throw error("Invalid escape in a string")
        }

        var code = try hexQuad()
        if (0xD800..<0xDC00).contains(code), bytes[index...].starts(with: Array("\\u".utf8)) {
            let resume = index
            index += 2
            let low = try hexQuad()
            if (0xDC00..<0xE000).contains(low) {
                code = 0x10000 + ((code - 0xD800) << 10) + (low - 0xDC00)
            } else {
                index = resume
            }
        }
        // A Swift string can't hold a lone surrogate.
        guard let scalar = Unicode.Scalar(code) else {
            replacedLoneSurrogate = true
            utf8.append(contentsOf: "\u{FFFD}".utf8)
            return
        }
        utf8.append(contentsOf: String(scalar).utf8)
    }

    private mutating func hexQuad() throws(JSONParseError) -> UInt32 {
        guard index + 4 <= bytes.count else { throw error("Invalid \\u escape in a string") }
        var code: UInt32 = 0
        for byte in bytes[index..<index + 4] {
            guard let digit = Character(Unicode.Scalar(byte)).hexDigitValue else {
                throw error("Invalid \\u escape in a string")
            }
            code = code * 16 + UInt32(digit)
        }
        index += 4
        return code
    }

    /// `-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?`, returned as written.
    private mutating func number() throws(JSONParseError) -> String {
        let start = index
        if current == UInt8(ascii: "-") { index += 1 }
        if current == UInt8(ascii: "0") {
            index += 1
        } else {
            try digits()
        }
        if current == UInt8(ascii: ".") {
            index += 1
            try digits()
        }
        if current == UInt8(ascii: "e") || current == UInt8(ascii: "E") {
            index += 1
            if current == UInt8(ascii: "+") || current == UInt8(ascii: "-") { index += 1 }
            try digits()
        }
        return String(decoding: bytes[start..<index], as: UTF8.self)
    }

    private mutating func digits() throws(JSONParseError) {
        let start = index
        while let byte = current, (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte) {
            index += 1
        }
        guard index > start else { throw error("Invalid number") }
    }

    private mutating func literal(_ word: String) throws(JSONParseError) {
        guard bytes[index...].starts(with: Array(word.utf8)) else { throw error("Unexpected character") }
        index += word.utf8.count
    }

    private mutating func expect(_ character: Character) throws(JSONParseError) {
        guard let ascii = character.asciiValue, current == ascii else {
            throw error(current == nil ? "Unexpected end of the JSON" : "Expected “\(character)”")
        }
        index += 1
    }

    private mutating func skipWhitespace() {
        while let byte = current, byte == 0x20 || byte == 0x0A || byte == 0x0D || byte == 0x09 {
            index += 1
        }
    }

    private mutating func skipByteOrderMark() {
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) {
            index = 3
        }
    }

    /// Lines and columns count from 1, columns in characters rather than bytes.
    private func error(_ message: String) -> JSONParseError {
        let before = bytes[..<min(index, bytes.count)]
        let lineStart = (before.lastIndex(of: 0x0A) ?? -1) + 1
        let line = before.count { $0 == 0x0A } + 1
        // Counts the bytes that start a UTF-8 sequence.
        let column = bytes[lineStart..<before.endIndex].count { $0 & 0xC0 != 0x80 } + 1
        return JSONParseError(message: message, line: line, column: column)
    }
}
