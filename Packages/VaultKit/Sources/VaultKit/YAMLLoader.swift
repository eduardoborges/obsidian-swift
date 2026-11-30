import Foundation
import Yams

/// Reads YAML into Swift values like `Yams.load`, but skips keys that aren't text instead of crashing.
/// Yams force-unwraps every key as a string, and an Obsidian template line like
/// `data: {{date:YYYY-MM-DD}}` is a map whose key is another map.
enum YAMLLoader {
    static func load(_ yaml: String) throws -> Any? {
        try Yams.compose(yaml: yaml).map(value)
    }

    /// One key of a map, with its value as `load` reads it and the node it came from.
    struct Entry {
        let key: String
        let value: Any
        let node: Node
    }

    /// A map's keys in the order the YAML lists them, which `load` loses. Nil for empty YAML. Throws `notAMapping`
    /// when the YAML holds something other than a map, and Yams' error when it can't read it, as for a key listed
    /// twice.
    static func loadMapping(_ yaml: String) throws -> [Entry]? {
        guard let node = try Yams.compose(yaml: yaml) else { return nil }
        guard case .mapping(let mapping) = node else { throw LoadError.notAMapping }
        var entries: [Entry] = []
        var seen: Set<String> = []
        for (key, value) in mapping {
            if key.tag.rawValue == Tag.Name.merge.rawValue {
                // A merged map's keys go where `<<` sits, unless the map sets them itself or an earlier source did.
                for source in value.sequence.map(Array.init) ?? [value] {
                    guard case .mapping(let merged) = source else { continue }
                    for (mergedKey, mergedValue) in merged {
                        guard case .scalar(let scalar) = mergedKey, !seen.contains(scalar.string),
                              !mapping.keys.contains(where: { $0.scalar?.string == scalar.string }) else { continue }
                        seen.insert(scalar.string)
                        entries.append(Entry(key: scalar.string, value: self.value(of: mergedValue), node: mergedValue))
                    }
                }
                continue
            }
            guard case .scalar(let scalar) = key, seen.insert(scalar.string).inserted else { continue }
            entries.append(Entry(key: scalar.string, value: self.value(of: value), node: value))
        }
        return entries
    }

    enum LoadError: Error {
        case notAMapping
    }

    static func value(of node: Node) -> Any {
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
