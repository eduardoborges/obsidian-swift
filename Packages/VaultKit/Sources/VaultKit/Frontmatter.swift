import Foundation
import Yams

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

    /// Whether the note has no body: no text at all, or frontmatter and a line break after it. Without that line
    /// break the caret is still on the closing `---`.
    public static func bodyIsEmpty(_ text: String) -> Bool {
        guard !text.isEmpty else { return true }
        guard let frontmatter = find(in: text) else { return false }
        return frontmatter.blockRange.upperBound == text.endIndex && text.last?.isLineBreak == true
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

/// One property of a note, as its frontmatter writes it.
public struct FrontmatterProperty: Equatable, Sendable {
    public let key: String
    /// As YAML reads it, except that text stays text: `"[[Note]]"` is the string `[[Note]]`, so it writes back
    /// the way it was written. `PropertyField` finds the link in it.
    public let value: BaseValue
    /// Each item's text as the YAML writes it, without quotes: `[[Note|alias]]` rather than the link's target.
    /// Empty for no value and for a nested map.
    public let values: [String]

    public init(key: String, value: BaseValue, values: [String]) {
        self.key = key
        self.value = value
        self.values = values
    }

    /// Whether the properties panel can write the value back. A nested map, or a list inside a list, can only be
    /// edited in the Markdown source.
    public var isEditable: Bool {
        !value.nestsCollections
    }
}

/// What the properties panel shows for a note: its frontmatter read with Yams, keys in the order they're written,
/// so the panel agrees with bases.
public struct NoteProperties: Equatable, Sendable {
    public let properties: [FrontmatterProperty]
    /// Whether the note has a frontmatter block, even an empty one.
    public let hasFrontmatter: Bool
    /// The block holds JSON, or another `{…}` map, rather than `key: value` lines. Obsidian reads it, and its first
    /// edit writes the block as YAML.
    public let isJSON: Bool
    /// Why the frontmatter can't be read as properties, or nil when it can. There are no properties then.
    public let problem: String?

    public init(properties: [FrontmatterProperty] = [], hasFrontmatter: Bool = false, isJSON: Bool = false, problem: String? = nil) {
        self.properties = properties
        self.hasFrontmatter = hasFrontmatter
        self.isJSON = isJSON
        self.problem = problem
    }

    public static func read(_ text: String) -> NoteProperties {
        guard let frontmatter = Frontmatter.find(in: text) else { return NoteProperties() }
        return read(yaml: String(text[frontmatter.yamlRange]))
    }

    /// `yaml` is what sits between the fences.
    public static func read(yaml: String) -> NoteProperties {
        let entries: [YAMLLoader.Entry]?
        do {
            entries = try YAMLLoader.loadMapping(yaml)
        } catch YAMLLoader.LoadError.notAMapping {
            return NoteProperties(hasFrontmatter: true, problem: "The frontmatter isn't a list of properties.")
        } catch YAMLLoader.LoadError.keyNotText {
            return NoteProperties(hasFrontmatter: true, problem: "A property name in the frontmatter isn't text, as in a template's {{…}}.")
        } catch YamlError.duplicatedKeysInMapping(let keys, _) {
            // Obsidian's YAML reader refuses a repeated key too.
            return NoteProperties(hasFrontmatter: true, problem: "The property “\(keys.first ?? "")” appears more than once.")
        } catch {
            return NoteProperties(hasFrontmatter: true, problem: "The frontmatter isn't valid YAML.")
        }
        guard let entries else { return NoteProperties(hasFrontmatter: true) }
        let properties = entries.map { entry in
            FrontmatterProperty(key: entry.key, value: BaseValue(plainYAML: entry.value), values: writtenItems(of: entry.node))
        }
        // Yams doesn't say how a map was written, so look for the brace that opens one.
        let isJSON = yaml.drop { $0.isWhitespace }.first == "{"
        return NoteProperties(properties: properties, hasFrontmatter: true, isJSON: isJSON)
    }

    public subscript(key: String) -> FrontmatterProperty? {
        properties.first { $0.key == key }
    }

    private static func writtenItems(of node: Node) -> [String] {
        switch node {
        case .scalar(let scalar):
            node.tag.rawValue == Tag.Name.null.rawValue ? [] : [scalar.string]
        case .sequence(let sequence):
            sequence.compactMap { item in
                guard case .scalar(let scalar) = item, item.tag.rawValue != Tag.Name.null.rawValue else { return nil }
                return scalar.string
            }
        case .mapping, .alias:
            []
        }
    }
}

extension Frontmatter {
    /// The properties Obsidian shows above a note, in the order they're written.
    public static func properties(in text: String) -> [FrontmatterProperty] {
        NoteProperties.read(text).properties
    }
}

extension BaseValue {
    /// A map, or a list that holds a map or another list: a value with no single line to edit it on.
    var nestsCollections: Bool {
        switch self {
        case .object: true
        case .list(let items): items.contains { if case .object = $0 { true } else if case .list = $0 { true } else { false } }
        default: false
        }
    }

    /// Like `init(yaml:)`, but text stays text, so a link or a web address writes back exactly as written.
    init(plainYAML value: Any?) {
        switch value {
        case let string as String: self = .string(string)
        case let list as [Any]: self = .list(list.map(BaseValue.init(plainYAML:)))
        case let object as [String: Any]: self = .object(object.mapValues(BaseValue.init(plainYAML:)))
        default: self = BaseValue(yaml: value)
        }
    }
}
