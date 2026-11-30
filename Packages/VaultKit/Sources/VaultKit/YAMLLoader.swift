import Foundation
import Yams

/// Reads YAML into Swift values like `Yams.load`, but skips keys that aren't text instead of crashing.
/// Yams force-unwraps every key as a string, and an Obsidian template line like
/// `data: {{date:YYYY-MM-DD}}` is a map whose key is another map.
enum YAMLLoader {
    static func load(_ yaml: String) throws -> Any? {
        try Yams.compose(yaml: yaml).map(value)
    }

    private static func value(of node: Node) -> Any {
        switch node {
        case .scalar(let scalar):
            // Yams reads a date and time written without a zone as UTC. Obsidian reads it as local time, and
            // keeps what it can't read as a date as text, where Yams would roll it over in UTC.
            if node.tag.rawValue == Tag.Name.timestamp.rawValue {
                return BaseDates.parse(scalar.string) ?? scalar.string
            }
            return node.any
        case .sequence(let sequence):
            return sequence.map(value)
        case .mapping(let mapping):
            var dictionary: [String: Any] = [:]
            // `<<: *defaults` merges another map in. The first map listed wins, and the map's own keys win over all of them.
            for (key, merged) in mapping where key.tag.rawValue == Tag.Name.merge.rawValue {
                for source in merged.sequence.map(Array.init) ?? [merged] {
                    if let entries = value(of: source) as? [String: Any] {
                        dictionary.merge(entries) { current, _ in current }
                    }
                }
            }
            for (key, value) in mapping where key.tag.rawValue != Tag.Name.merge.rawValue {
                guard case .scalar(let scalar) = key else { continue }
                dictionary[scalar.string] = self.value(of: value)
            }
            return dictionary
        case .alias:
            // `Yams.compose` already replaces aliases with the node they point to.
            return NSNull()
        }
    }
}
