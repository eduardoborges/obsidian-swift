import Foundation

/// How the file explorer orders each folder, under the names Obsidian gives the orders.
public enum ExplorerSortOrder: String, CaseIterable, Sendable {
    /// File name, A to Z.
    case alphabetical
    /// File name, Z to A.
    case alphabeticalReverse
    /// Modified time, new to old.
    case byModifiedTime
    /// Modified time, old to new.
    case byModifiedTimeReverse
    /// Created time, new to old.
    case byCreatedTime
    /// Created time, old to new.
    case byCreatedTimeReverse
}

/// When a file was created and last modified, as `stat` gives them.
public struct FileDates: Equatable, Sendable {
    public let created: Date
    public let modified: Date

    public init(created: Date, modified: Date) {
        self.created = created
        self.modified = modified
    }
}

/// The file explorer's view of the vault's tree: sorted, and narrowed to what a filter matches.
public enum FileExplorer {
    /// `items` in `order`, folder by folder. Folders stay above files. They have no dates of their own in
    /// Obsidian, so they keep their names' order, A to Z, unless the order is Z to A. Files sort by name in
    /// Finder's order, or by `dates` with the name breaking a tie. A file without dates counts as the oldest.
    public static func sorted(_ items: [VaultItem], by order: ExplorerSortOrder, dates: [String: FileDates]) -> [VaultItem] {
        let sortedItems = items.map { item in
            guard let children = item.children else { return item }
            var folder = item
            folder.children = sorted(children, by: order, dates: dates)
            return folder
        }
        return sortedItems.sorted { lhs, rhs in
            if (lhs.kind == .folder) != (rhs.kind == .folder) {
                return lhs.kind == .folder
            }
            let byName = lhs.url.lastPathComponent.localizedStandardCompare(rhs.url.lastPathComponent)
            let reversesNames = order == .alphabeticalReverse
            guard lhs.kind != .folder, let date = date(for: order) else {
                return byName == (reversesNames ? .orderedDescending : .orderedAscending)
            }
            let left = dates[lhs.path].map(date) ?? .distantPast
            let right = dates[rhs.path].map(date) ?? .distantPast
            if left != right {
                return isNewestFirst(order) ? left > right : left < right
            }
            return byName == .orderedAscending
        }
    }

    /// The items whose path from the vault folder holds `query`, ignoring case and accents, with the folders
    /// that lead to them, as Obsidian 1.14.4's file explorer search matches the full path. A folder that matches
    /// keeps everything inside. A query that starts with `-`, like `-Arquivo`, keeps everything but the items
    /// whose path holds the rest, so a folder that matches goes with everything inside, also as in Obsidian. A
    /// query of only spaces keeps everything.
    public static func filtered(_ items: [VaultItem], matching query: String) -> [VaultItem] {
        let query = query.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return items }
        let excluded = query.dropFirst().trimmingCharacters(in: .whitespaces)
        if query.hasPrefix("-"), !excluded.isEmpty {
            return leavingOut(items, excluded)
        }
        return filter(items, query)
    }

    private static func filter(_ items: [VaultItem], _ query: String) -> [VaultItem] {
        items.compactMap { item in
            if item.path.localizedStandardContains(query) {
                return item
            }
            guard let children = item.children else { return nil }
            let matches = filter(children, query)
            guard !matches.isEmpty else { return nil }
            var folder = item
            folder.children = matches
            return folder
        }
    }

    private static func leavingOut(_ items: [VaultItem], _ term: String) -> [VaultItem] {
        items.compactMap { item in
            if item.path.localizedStandardContains(term) {
                return nil
            }
            guard let children = item.children else { return item }
            var folder = item
            folder.children = leavingOut(children, term)
            return folder
        }
    }

    private static func date(for order: ExplorerSortOrder) -> ((FileDates) -> Date)? {
        switch order {
        case .alphabetical, .alphabeticalReverse: nil
        case .byModifiedTime, .byModifiedTimeReverse: \.modified
        case .byCreatedTime, .byCreatedTimeReverse: \.created
        }
    }

    private static func isNewestFirst(_ order: ExplorerSortOrder) -> Bool {
        order == .byModifiedTime || order == .byCreatedTime
    }
}

extension VaultIndex {
    /// Every indexed file's dates, by path, for sorting the file explorer by time.
    public var fileDates: [String: FileDates] {
        allEntries.compactMapValues { entry in
            guard let created = entry.record.created, let modified = entry.record.modified else { return nil }
            return FileDates(created: created, modified: modified)
        }
    }
}
