import Foundation

/// The properties a vault's notes use: their names, to suggest when adding one, and the type each one's values
/// have, for a property the vault doesn't declare a type for.
public struct PropertyCatalog: Equatable, Sendable {
    /// The most used first, then by name.
    public let names: [String]
    /// Only for properties with a value in some note. A property no note fills in takes its type from its own value.
    public let inferredTypes: [String: PropertyType]

    public init(names: [String] = [], inferredTypes: [String: PropertyType] = [:]) {
        self.names = names
        self.inferredTypes = inferredTypes
    }

    init(records: some Sequence<BaseRecord>) {
        var values: [String: [BaseValue]] = [:]
        for record in records {
            for (key, value) in record.properties {
                values[key, default: []].append(value)
            }
        }
        names = values.keys.sorted { lhs, rhs in
            let (left, right) = (values[lhs]!.count, values[rhs]!.count)
            return left != right ? left > right : lhs.localizedStandardCompare(rhs) == .orderedAscending
        }
        var types: [String: PropertyType] = [:]
        for (key, keyValues) in values where keyValues.contains(where: { !$0.isEmpty }) {
            types[key] = PropertyType.inferred(forKey: key, from: keyValues)
        }
        inferredTypes = types
    }
}

extension VaultIndex {
    /// The properties every note in the index uses.
    public func propertyCatalog() -> PropertyCatalog {
        PropertyCatalog(records: allEntries.values.lazy.filter { $0.item.kind == .note }.map(\.record))
    }
}
