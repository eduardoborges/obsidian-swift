import Foundation
import Yams

/// Changes a base's settings by writing the whole file again. Key order and quoting stay as they were,
/// lists are indented under their key like the examples in Obsidian's help, and YAML comments are lost.
public enum BaseFileWriter {
    /// Sets the summary under one column of a view, or removes it when `name` is `nil`.
    public static func settingSummary(_ name: String?, forColumn key: String, inView index: Int, of original: String) throws(BaseError) -> String {
        let emoji = try EmojiPlaceholders([original, key, name ?? ""])
        let source = emoji.hiding(original)
        let key = emoji.hiding(key)
        let name = name.map(emoji.hiding)
        let node: Node?
        do {
            node = try Yams.compose(yaml: source)
        } catch {
            throw .invalidFile("This base isn't valid YAML: \(error)")
        }
        guard case .mapping(var root) = node, case .sequence(var views) = root["views"],
              views.indices.contains(index), case .mapping(var view) = views[index] else {
            throw .invalidFile("This base has no view \(index + 1) to change.")
        }

        var summaries: Node.Mapping = if case .mapping(let existing) = view["summaries"] { existing } else { [:] }
        // The file may name the column `note.autor` where the table says `autor`. A new summary uses the
        // spelling from the view's `order`, so both name the column the same way.
        let order: [Node] = if case .sequence(let columns) = view["order"] { Array(columns) } else { [] }
        let keyNode = summaries.keys.first { $0.string.map(BaseFile.columnKey) == key }
            ?? order.first { $0.string.map(BaseFile.columnKey) == key }.flatMap(\.string).map { Node($0) }
            ?? Node(key)
        summaries[keyNode] = name.map { Node($0) }
        view["summaries"] = summaries.isEmpty ? nil : .mapping(summaries)
        views[index] = .mapping(view)
        root["views"] = .sequence(views)

        let yaml: String
        do {
            yaml = try Yams.serialize(node: .mapping(root), indent: 2, width: -1, allowUnicode: true)
        } catch {
            throw .invalidFile("Couldn't write the base: \(error)")
        }
        let indented = emoji.restoring(indentingLists(yaml))
        return source.contains("\r\n") ? indented.replacingOccurrences(of: "\n", with: "\r\n") : indented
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
