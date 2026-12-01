import Foundation

/// A note whose name or alias the open note writes as plain text, with each place it does.
public struct UnlinkedMentionGroup: Equatable, Sendable, Identifiable {
    /// The note the text names.
    public let note: VaultItem
    /// In the order they appear in the open note.
    public let mentions: [Mention]

    public var id: String { note.path }
}

/// The Unlinked mentions of Obsidian's Outgoing links pane: text in one note that matches the name or an alias of
/// another note, and could become a link to it.
public enum UnlinkedMentions {
    /// A note the text might name.
    public struct Candidate: Sendable {
        public let note: VaultItem
        public let aliases: [String]

        public init(note: VaultItem, aliases: [String] = []) {
            self.note = note
            self.aliases = aliases
        }
    }

    /// The candidates whose name or alias `text`, the note at `notePath`, writes as plain text, sorted by note
    /// name. The rules are the backlinks pane's: a whole word in any case, outside links, tags, code and the
    /// frontmatter. Where names overlap, as `Nota` inside `Nota 1`, the longer one takes the text. Notes that share
    /// a name each get the mention, since it could mean either of them.
    public static func find(in text: String, at notePath: String, candidates: [Candidate]) -> [UnlinkedMentionGroup] {
        // Every name, folded, with the notes it names.
        var notesByName: [String: (written: String, notes: [VaultItem])] = [:]
        for candidate in candidates where candidate.note.kind == .note && candidate.note.path != notePath {
            var seen: Set<String> = []
            for name in [candidate.note.name] + candidate.aliases {
                let name = name.trimmingCharacters(in: .whitespaces)
                let folded = LinkResolver.normalized(name)
                guard !name.isEmpty, seen.insert(folded).inserted else { continue }
                notesByName[folded, default: (name, [])].notes.append(candidate.note)
            }
        }
        guard !notesByName.isEmpty else { return [] }

        let scan = NoteScan(text: text, propertyLinks: [])
        // Searching a Swift string converts its indexes on every call. A copy in an NSString's own storage searches
        // about seven times faster, 20 ms for a 30 KB note against a few hundred names.
        let searchable: NSString = NSMutableString(string: text)
        let names = notesByName.sorted { lhs, rhs in
            lhs.key.count != rhs.key.count ? lhs.key.count > rhs.key.count : lhs.key < rhs.key
        }
        var taken: [Range<String.Index>] = []
        var mentionsByPath: [String: (note: VaultItem, ranges: [Range<String.Index>])] = [:]
        for (folded, entry) in names where NoteScan.mayHoldWholeWord(folded, in: scan.foldedText) {
            let found = scan.plainMentionRanges(of: entry.written, in: searchable).filter { range in
                !taken.contains { $0.overlaps(range) }
            }
            guard !found.isEmpty else { continue }
            taken += found
            for note in entry.notes {
                mentionsByPath[note.path, default: (note, [])].ranges += found
            }
        }

        return mentionsByPath.values
            .map { entry in
                let ranges = entry.ranges.sorted { $0.lowerBound < $1.lowerBound }
                return UnlinkedMentionGroup(note: entry.note, mentions: ranges.map { scan.mention(at: $0) })
            }
            .sorted { lhs, rhs in
                switch lhs.note.name.localizedStandardCompare(rhs.note.name) {
                case .orderedAscending: true
                case .orderedDescending: false
                case .orderedSame: lhs.note.path < rhs.note.path
                }
            }
    }
}

extension NoteScan {
    /// Each place `name` is written as plain text, in the order they appear. `searchable` holds the same text.
    func plainMentionRanges(of name: String, in searchable: NSString) -> [Range<String.Index>] {
        var found: [Range<String.Index>] = []
        var searchStart = 0
        while searchStart < searchable.length {
            let hit = searchable.range(of: name, options: .caseInsensitive, range: NSRange(location: searchStart, length: searchable.length - searchStart))
            guard hit.location != NSNotFound else { break }
            searchStart = NSMaxRange(hit)
            if let range = Range(hit, in: text), isPlainMention(range, of: name) {
                found.append(range)
            }
        }
        return found
    }
}

extension Mention {
    /// The edit that turns this plain mention into a link to `note`, the same link `linking(to:in:resolver:)` writes,
    /// for an editor that takes edits so the change can be undone.
    public func linkingEdit(to note: VaultItem, in text: String, resolver: LinkResolver) throws(LinkingError) -> TextEdit {
        let linked = try linking(to: note, in: text, resolver: resolver) as NSString
        let grown = linked.length - (text as NSString).length
        let replacement = linked.substring(with: NSRange(location: range.location, length: range.length + grown))
        return TextEdit(range: range, replacement: replacement)
    }
}
