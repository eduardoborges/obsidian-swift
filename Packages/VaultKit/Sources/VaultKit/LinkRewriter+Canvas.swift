import Foundation

extension LinkRewriter {
    /// A canvas's text with the vault paths of its file cards and group backgrounds moved. Only those strings
    /// change, so the rest of the file stays byte for byte as written. Nil when no path changes, or when the text
    /// isn't valid JSON. Links inside text cards stay as written.
    public func rewriteCanvas(_ text: String) -> Rewrite? {
        guard (try? JSONParser.parse(text)) != nil else { return nil }
        var bytes = Array(text.utf8)
        var count = 0
        for string in Self.nodePathStrings(in: bytes).reversed() {
            guard let path = move.movedPath(string.value) else { continue }
            bytes.replaceSubrange(string.range, with: OrderedJSON.quoted(path).utf8)
            count += 1
        }
        guard count > 0 else { return nil }
        return Rewrite(text: String(decoding: bytes, as: UTF8.self), linkCount: count, edits: [])
    }

    /// The `file` and `background` strings of the objects in the top-level `nodes` array: where each literal
    /// sits, quotes included, as byte offsets, and what it reads as. `bytes` must be valid JSON.
    static func nodePathStrings(in bytes: [UInt8]) -> [(range: Range<Int>, value: String)] {
        struct Container {
            let isObject: Bool
            /// The key whose value comes next or is being read.
            var key: String?
            var expectsKey: Bool
        }
        var stack: [Container] = []
        var found: [(range: Range<Int>, value: String)] = []
        var index = 0
        while index < bytes.count {
            switch bytes[index] {
            case UInt8(ascii: "{"):
                stack.append(Container(isObject: true, expectsKey: true))
            case UInt8(ascii: "["):
                stack.append(Container(isObject: false, expectsKey: false))
            case UInt8(ascii: "}"), UInt8(ascii: "]"):
                _ = stack.popLast()
            case UInt8(ascii: ":"):
                stack[stack.count - 1].expectsKey = false
            case UInt8(ascii: ","):
                if stack.last?.isObject == true {
                    stack[stack.count - 1].expectsKey = true
                }
            case UInt8(ascii: "\""):
                let start = index
                index += 1
                while bytes[index] != UInt8(ascii: "\"") {
                    index += bytes[index] == UInt8(ascii: "\\") ? 2 : 1
                }
                let literal = bytes[start...index]
                if let top = stack.last, top.isObject, top.expectsKey {
                    stack[stack.count - 1].key = decoded(literal)
                } else if stack.count == 3, stack[0].key == "nodes", !stack[1].isObject,
                          let key = stack[2].key, key == "file" || key == "background", let value = decoded(literal) {
                    found.append((start..<index + 1, value))
                }
            default:
                break
            }
            index += 1
        }
        return found
    }

    /// A JSON string literal's value. Most have no escapes, and skip the parser.
    private static func decoded(_ literal: ArraySlice<UInt8>) -> String? {
        let inner = literal.dropFirst().dropLast()
        guard inner.contains(UInt8(ascii: "\\")) else { return String(decoding: inner, as: UTF8.self) }
        return (try? JSONSerialization.jsonObject(with: Data(literal), options: .fragmentsAllowed)) as? String
    }
}

extension FileMove {
    /// The same move undone, which maps a path after the move back to where it was.
    var reversed: FileMove {
        FileMove(source: destination, destination: source)
    }
}
