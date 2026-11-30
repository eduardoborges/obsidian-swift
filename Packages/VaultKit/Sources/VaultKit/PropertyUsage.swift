import Foundation

/// A property in Obsidian's All properties pane: its name, its type and how many notes have it.
public struct PropertyUsage: Equatable, Sendable, Identifiable {
    /// As most notes write it.
    public let name: String
    public let type: PropertyType
    /// The notes that have the property, in any case, as `searchQuery` finds them.
    public let noteCount: Int

    public var id: String { LinkResolver.normalized(name) }

    /// Obsidian's search for notes with the property: `[status]`. A name with a colon or a bracket goes in quotes,
    /// which the search reads as one name.
    public var searchQuery: String {
        name.contains(where: { ":[]".contains($0) }) && !name.contains("\"") ? "[\"\(name)\"]" : "[\(name)]"
    }

    /// The properties in `records`, the notes' base records. A property's type is the one Obsidian fixes for it,
    /// the one `declared` gives (the vault's `types.json`), or the one most of its values have.
    public static func list(in records: some Sequence<BaseRecord>, declared: [String: PropertyType], order: PaneSortOrder) -> [PropertyUsage] {
        var counts: [String: Int] = [:]
        var spellings: [String: [String: Int]] = [:]
        var noteRecords: [BaseRecord] = []
        for record in records where record.item.kind == .note {
            noteRecords.append(record)
            // Two spellings in one note, like `Status` and `status`, still count the note once.
            var seen: Set<String> = []
            for key in record.properties.keys {
                let folded = LinkResolver.normalized(key)
                spellings[folded, default: [:]][key, default: 0] += 1
                if seen.insert(folded).inserted {
                    counts[folded, default: 0] += 1
                }
            }
        }
        let catalog = PropertyCatalog(records: noteRecords)
        let usage = counts.map { folded, count in
            let name = spellings[folded]!.max { lhs, rhs in lhs.value != rhs.value ? lhs.value < rhs.value : lhs.key > rhs.key }!.key
            return PropertyUsage(name: name, type: .resolved(forKey: name, declared: declared, catalog: catalog), noteCount: count)
        }
        return usage.sorted { lhs, rhs in
            if order == .frequency, lhs.noteCount != rhs.noteCount {
                return lhs.noteCount > rhs.noteCount
            }
            switch lhs.name.localizedStandardCompare(rhs.name) {
            case .orderedAscending: return true
            case .orderedDescending: return false
            case .orderedSame: return lhs.name < rhs.name
            }
        }
    }
}

extension VaultIndex {
    /// Every property the vault's notes have, for the All properties pane.
    public func propertyUsage(declared: [String: PropertyType], order: PaneSortOrder) -> [PropertyUsage] {
        PropertyUsage.list(in: allEntries.values.lazy.map(\.record), declared: declared, order: order)
    }
}
