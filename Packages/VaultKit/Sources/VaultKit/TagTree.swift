import Foundation

/// A tag in Obsidian's Tags pane, with the notes that have it.
public struct TagNode: Equatable, Sendable, Identifiable {
    /// The whole tag without `#`, as most notes write it: `ideia/visual`.
    public let tag: String
    /// What the pane shows: the last part of a nested tag, `visual`, or the whole tag in a flat list.
    public let label: String
    /// The notes with the tag or a tag nested under it, the notes `searchQuery` finds.
    public let noteCount: Int
    /// The tags one level under it. Nil when there are none, so `OutlineGroup` shows no disclosure arrow.
    public let children: [TagNode]?

    public var id: String { LinkResolver.normalized(tag) }

    /// Obsidian's search for the tag, which finds the tags nested under it too.
    public var searchQuery: String { "tag:#" + tag }
}

/// How the Tags and All properties panes order their rows, as Obsidian's Change sort order menu offers.
public enum PaneSortOrder: String, CaseIterable, Sendable {
    /// A to Z.
    case name
    /// The most used first, then A to Z.
    case frequency
}

public enum TagTree {
    /// The tags in `tagsByNote`, each note's tags as `NoteMetadata.tags` lists them. Nested, the tree has a node for
    /// each part of a nested tag, as `ideia` above `ideia/visual`. Flat, it lists the tags notes write, each with the
    /// same count. Case doesn't count: a tag shows the way most notes write it.
    public static func nodes(from tagsByNote: some Sequence<[String]>, nested: Bool, order: PaneSortOrder) -> [TagNode] {
        var counts: [String: Int] = [:]
        var spellings: [String: [String: Int]] = [:]
        var written: Set<String> = []
        for tags in tagsByNote {
            var seen: Set<String> = []
            for tag in tags {
                let parts = tag.split(separator: "/")
                guard !parts.isEmpty else { continue }
                written.insert(LinkResolver.normalized(parts.joined(separator: "/")))
                for end in parts.indices {
                    let spelled = parts[...end].joined(separator: "/")
                    let key = LinkResolver.normalized(spelled)
                    spellings[key, default: [:]][spelled, default: 0] += 1
                    if seen.insert(key).inserted {
                        counts[key, default: 0] += 1
                    }
                }
            }
        }

        func spelling(of key: String) -> String {
            // The spelling most notes use, and the first in code point order on a tie, so the pane doesn't flicker.
            spellings[key]!.max { lhs, rhs in lhs.value != rhs.value ? lhs.value < rhs.value : lhs.key > rhs.key }!.key
        }

        guard nested else {
            return sorted(written.map { key in
                TagNode(tag: spelling(of: key), label: spelling(of: key), noteCount: counts[key]!, children: nil)
            }, by: order)
        }

        var childKeys: [String: [String]] = [:]
        var roots: [String] = []
        for key in counts.keys {
            if let slash = key.lastIndex(of: "/") {
                childKeys[String(key[..<slash]), default: []].append(key)
            } else {
                roots.append(key)
            }
        }
        func node(_ key: String) -> TagNode {
            let tag = spelling(of: key)
            let children = childKeys[key].map { sorted($0.map(node), by: order) }
            return TagNode(tag: tag, label: String(tag.split(separator: "/").last!), noteCount: counts[key]!, children: children)
        }
        return sorted(roots.map(node), by: order)
    }

    static func sorted(_ nodes: [TagNode], by order: PaneSortOrder) -> [TagNode] {
        nodes.sorted { lhs, rhs in
            if order == .frequency, lhs.noteCount != rhs.noteCount {
                return lhs.noteCount > rhs.noteCount
            }
            switch lhs.label.localizedStandardCompare(rhs.label) {
            case .orderedAscending: return true
            case .orderedDescending: return false
            case .orderedSame: return lhs.tag < rhs.tag
            }
        }
    }
}

extension VaultIndex {
    /// Every tag the vault's notes have, for the Tags pane.
    public func tagNodes(nested: Bool, order: PaneSortOrder) -> [TagNode] {
        TagTree.nodes(from: allEntries.values.lazy.compactMap { $0.metadata?.tags }, nested: nested, order: order)
    }
}
