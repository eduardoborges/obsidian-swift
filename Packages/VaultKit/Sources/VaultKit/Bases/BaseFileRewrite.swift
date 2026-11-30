import Foundation
import Yams

/// Writes a whole base again from its tree, for the changes `BaseFileWriter` can't make line by line. Key
/// order stays as it was, and so does quoting, except that libyaml won't write a `|` or `|-` block whose
/// lines end in spaces, so such a value comes out on one line in double quotes with `\n` escapes. Lists are
/// indented under their key like the examples in Obsidian's help, and YAML comments are lost.
enum BaseFileRewrite {
    static func text(of root: Node.Mapping, crlf: Bool) throws(BaseError) -> String {
        let emoji = try EmojiPlaceholders(strings(in: .mapping(root)))
        let yaml: String
        do {
            yaml = try Yams.serialize(node: replacingStrings(in: .mapping(root), emoji.hiding), indent: 2, width: -1, allowUnicode: true)
        } catch {
            throw .invalidFile("Couldn't write the base: \(error)")
        }
        let text = emoji.restoring(indentingLists(yaml))
        return crlf ? text.replacingOccurrences(of: "\n", with: "\r\n") : text
    }

    /// libyaml writes a list under a key at the key's own column (`order:` then `- a`). This indents it two
    /// more spaces, the way the base files in Obsidian's help are written.
    static func indentingLists(_ yaml: String) -> String {
        let lines = yaml.split(separator: "\n", omittingEmptySubsequences: false)
        // The columns of keys whose list is being pushed right, innermost last.
        var listKeys: [Int] = []
        var output: [String] = []

        for (number, line) in lines.enumerated() {
            let indent = line.prefix { $0 == " " }.count
            let content = line.dropFirst(indent)
            guard !content.isEmpty else {
                output.append(String(line))
                continue
            }
            let isItem = isListItem(content)
            while let column = listKeys.last, !(indent > column || (indent == column && isItem)) {
                listKeys.removeLast()
            }
            output.append(String(repeating: " ", count: listKeys.count * 2) + line)

            // `key:` with nothing after it, followed by items at the key's column, starts such a list.
            guard content.hasSuffix(":"),
                  let next = lines[(number + 1)...].first(where: { !$0.allSatisfy(\.isWhitespace) }) else { continue }
            let keyColumn = indent + (isItem ? 2 : 0)
            let nextIndent = next.prefix { $0 == " " }.count
            if nextIndent == keyColumn, isListItem(next.dropFirst(nextIndent)) {
                listKeys.append(keyColumn)
            }
        }
        return output.joined(separator: "\n")
    }

    private static func isListItem(_ content: Substring) -> Bool {
        content == "-" || content.hasPrefix("- ")
    }

    private static func strings(in node: Node) -> [String] {
        switch node {
        case .scalar(let scalar): [scalar.string]
        case .sequence(let sequence): sequence.flatMap { strings(in: $0) }
        case .mapping(let mapping): mapping.flatMap { strings(in: $0.key) + strings(in: $0.value) }
        case .alias: []
        }
    }

    /// The same tree with `transform` applied to every key and scalar. Anchors are left out, since
    /// `Yams.compose` already copied each one in where its aliases were.
    private static func replacingStrings(in node: Node, _ transform: (String) -> String) -> Node {
        switch node {
        case .scalar(let scalar):
            .scalar(.init(transform(scalar.string), scalar.tag, scalar.style, scalar.mark))
        case .sequence(let sequence):
            .sequence(.init(sequence.map { replacingStrings(in: $0, transform) }, sequence.tag, sequence.style, sequence.mark))
        case .mapping(let mapping):
            .mapping(.init(
                mapping.map { (replacingStrings(in: $0.key, transform), replacingStrings(in: $0.value, transform)) },
                mapping.tag, mapping.style, mapping.mark
            ))
        case .alias:
            node
        }
    }
}

/// libyaml writes characters past U+FFFF, most emoji among them, as `\U0001F3E0` escapes inside quotes, and
/// vault folder names are full of them. The writer gets private-use characters in their place, which libyaml
/// leaves alone, and the emoji go back in afterwards.
private struct EmojiPlaceholders {
    private var placeholders: [Unicode.Scalar: Unicode.Scalar] = [:]
    private var originals: [Unicode.Scalar: Unicode.Scalar] = [:]

    init(_ texts: [String]) throws(BaseError) {
        let used = Set(texts.flatMap(\.unicodeScalars))
        var free = (0xE000...0xF8FF).lazy.compactMap(Unicode.Scalar.init).filter { !used.contains($0) }.makeIterator()
        for scalar in used where scalar.value > 0xFFFF {
            guard let placeholder = free.next() else { throw .invalidFile("This base has too many different emoji to rewrite.") }
            placeholders[scalar] = placeholder
            originals[placeholder] = scalar
        }
    }

    func hiding(_ text: String) -> String {
        Self.replacing(text, placeholders)
    }

    func restoring(_ text: String) -> String {
        Self.replacing(text, originals)
    }

    private static func replacing(_ text: String, _ map: [Unicode.Scalar: Unicode.Scalar]) -> String {
        guard !map.isEmpty else { return text }
        var scalars = String.UnicodeScalarView()
        scalars.append(contentsOf: text.unicodeScalars.map { map[$0] ?? $0 })
        return String(scalars)
    }
}
