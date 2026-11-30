import Foundation

/// Finds the file a link points to, the way Obsidian does.
///
/// From the note that holds it, a link resolves in this order:
/// 1. An empty target, as in `[[#Heading]]`, is the note itself.
/// 2. A target that starts with `./` or `../` is relative to the note's folder, and no other match is tried.
/// 3. A vault path, as in `[[Projetos/Roteiro do app]]`, wins over any other match. An Obsidian developer said so
///    on its forum, and the help pages don't cover it.
/// 4. Otherwise any file whose path ends with the target. When several do, the one whose folder shares the
///    most folders with the note's folder wins, then the shortest path, then the first in alphabetical order.
///    Obsidian doesn't document how it breaks that tie. This order keeps `[[2026-10-09]]` written in one
///    journal folder pointing at the daily note in that same folder.
///
/// Matching ignores case and Unicode normalization.
public struct LinkResolver: Sendable {
    private struct Entry: Sendable {
        let file: VaultItem
        /// The path as links write it: notes without `.md`, attachments with their extension.
        let linkPath: String
        let fullPath: String
        let folders: [Substring]

        /// The tie-break between files that match a link equally well: the shortest path, then alphabetical.
        static func comesFirst(_ lhs: Entry, _ rhs: Entry) -> Bool {
            let (lhsLength, rhsLength) = (lhs.file.path.count, rhs.file.path.count)
            return lhsLength != rhsLength ? lhsLength < rhsLength : lhs.fullPath < rhs.fullPath
        }
    }

    /// Keyed by the file name in `linkPath` and in `fullPath`, since a link that matches a file ends with
    /// one of them. Backlinks resolve every link in the vault, and checking every file for each link would
    /// take about 60 ms on an 800-file vault. Each list is in `Entry.comesFirst` order.
    private let entriesByName: [String: [Entry]]
    /// Keyed by `fullPath`, and by `linkPath` for notes.
    private let entriesByPath: [String: Entry]

    public init(tree: [VaultItem]) {
        let entries = tree.allFiles
            .map { (file: VaultItem) -> Entry in
                let linkPath = Self.normalized(Self.linkPath(of: file))
                let fullPath = Self.normalized(file.path)
                return Entry(file: file, linkPath: linkPath, fullPath: fullPath, folders: Self.folders(of: fullPath))
            }
            .sorted(by: Entry.comesFirst)
        var entriesByName: [String: [Entry]] = [:]
        for entry in entries {
            for name in Set([Self.fileName(in: entry.linkPath), Self.fileName(in: entry.fullPath)]) {
                entriesByName[name, default: []].append(entry)
            }
        }
        self.entriesByName = entriesByName

        // A note's link path goes in first, so `[[Note]]` finds `Note.md` before a file named just `Note`.
        var entriesByPath: [String: Entry] = [:]
        for entry in entries where entry.file.kind == .note {
            entriesByPath[entry.linkPath] = entriesByPath[entry.linkPath] ?? entry
        }
        for entry in entries {
            entriesByPath[entry.fullPath] = entriesByPath[entry.fullPath] ?? entry
        }
        self.entriesByPath = entriesByPath
    }

    /// Whether `[[Treino]]`, `[[Saúde/Treino]]` or `[[grafico-cargas.png]]` points to any file, without knowing
    /// which note holds it. With several matches the shortest path wins. An empty target matches nothing.
    public func resolve(_ link: WikiLink) -> VaultItem? {
        resolve(target: link.target, from: nil)
    }

    /// The file a link in the note at `sourcePath` points to.
    public func resolve(_ link: WikiLink, from sourcePath: String) -> VaultItem? {
        resolve(target: link.target, from: sourcePath)
    }

    /// A Markdown link such as `Projetos/Roteiro%20do%20app.md#Fase%201`, from the note at `notePath`. The path
    /// resolves like a wikilink's target, so `Nota` finds `Nota.md`. When nothing matches the whole path, as
    /// after its folder moved, the link falls back to the file's name. Web links resolve to nothing.
    public func resolve(markdownPath destination: String, from notePath: String) -> VaultItem? {
        guard let destination = MarkdownLinkDestination(destination) else { return nil }
        return resolve(target: destination.path, from: notePath, fallingBackToName: true)
    }

    /// The shortest target that points to `file` from any note: its name when no other file has it, or else
    /// its name with as many of its folders as it takes to tell it apart, up to its vault path. Notes leave out
    /// `.md`. Taking only what no other file matches keeps the link right in Obsidian too, whatever its tie-break.
    public func linkTarget(for file: VaultItem) -> String {
        let components = Self.linkPath(of: file).split(separator: "/")
        for count in 1..<max(components.count, 1) {
            let suffix = components.suffix(count).joined(separator: "/")
            if matches(for: Self.normalized(suffix)).count == 1 {
                return suffix
            }
        }
        return components.joined(separator: "/")
    }

    /// The path as a wikilink writes it: notes without `.md`, other files with their extension.
    static func linkPath(of file: VaultItem) -> String {
        file.kind == .note ? String(file.path.dropLast(3)) : file.path
    }

    /// The file a link from the index points to. `notePath` is the note that holds the link.
    public func resolve(_ link: IndexedLink, from notePath: String) -> VaultItem? {
        switch link.source {
        case .wikiLink, .property: resolve(WikiLink(target: link.target, heading: link.subpath), from: notePath)
        case .markdownLink: resolve(markdownPath: link.target, from: notePath)
        }
    }

    private func resolve(target: String, from sourcePath: String?, fallingBackToName: Bool = false) -> VaultItem? {
        var target = Self.normalized(target)
        guard !target.isEmpty else {
            return sourcePath.flatMap { entriesByPath[Self.normalized($0)]?.file }
        }
        if target.hasPrefix("./") || target.hasPrefix("../") {
            if let path = Self.path(target, relativeTo: Self.folders(ofSource: sourcePath)), let entry = entriesByPath[path] {
                return entry.file
            }
        } else {
            // A path from the vault folder may start with a slash.
            if target.hasPrefix("/") {
                target = String(target.drop { $0 == "/" })
            }
            if let entry = entriesByPath[target] {
                return entry.file
            }
            if let entry = closest(of: matches(for: target), to: sourcePath) {
                return entry.file
            }
        }
        guard fallingBackToName else { return nil }
        return closest(of: matches(for: Self.fileName(in: target)), to: sourcePath)?.file
    }

    /// The files whose link path or full path is `target` or ends with `/target`, in tie-break order.
    private func matches(for target: String) -> [Entry] {
        let suffix = "/" + target
        return entriesByName[Self.fileName(in: target)]?.filter { entry in
            entry.linkPath == target || entry.fullPath == target
                || entry.linkPath.hasSuffix(suffix) || entry.fullPath.hasSuffix(suffix)
        } ?? []
    }

    /// The match whose folder shares the most leading folders with the source's folder. On a tie, the first.
    private func closest(of matches: [Entry], to sourcePath: String?) -> Entry? {
        // Most links match one file. Backlinks resolve every link in the vault, so the source's folders,
        // which cost a normalization, are only worked out for the few that match more.
        guard matches.count > 1 else { return matches.first }
        let sourceFolders = Self.folders(ofSource: sourcePath)
        var best: Entry?
        var bestShared = -1
        for entry in matches {
            let shared = zip(entry.folders, sourceFolders).prefix { $0 == $1 }.count
            if shared > bestShared {
                best = entry
                bestShared = shared
            }
        }
        return best
    }

    /// `target` taken from `folders`, with `.` and `..` worked out. Nil when it climbs above the vault folder.
    private static func path(_ target: String, relativeTo folders: [Substring]) -> String? {
        var components = folders
        for component in target.split(separator: "/", omittingEmptySubsequences: true) {
            switch component {
            case ".": continue
            case "..":
                guard components.popLast() != nil else { return nil }
            default: components.append(component)
            }
        }
        return components.joined(separator: "/")
    }

    /// Obsidian matches links case-insensitively. Names are NFC-normalized too, since file
    /// names on disk can be decomposed.
    static func normalized(_ name: String) -> String {
        name.precomposedStringWithCanonicalMapping.lowercased()
    }

    private static func fileName(in path: String) -> String {
        guard let slash = path.lastIndex(of: "/") else { return path }
        return String(path[path.index(after: slash)...])
    }

    private static func folders(of path: String) -> [Substring] {
        path.split(separator: "/").dropLast()
    }

    private static func folders(ofSource sourcePath: String?) -> [Substring] {
        sourcePath.map { folders(of: normalized($0)) } ?? []
    }
}

/// A Markdown link's destination inside the vault, percent-decoded: `Projetos/Roteiro%20do%20app.md#Fase%201` is
/// the path `Projetos/Roteiro do app.md` and the heading `Fase 1`.
public struct MarkdownLinkDestination: Equatable, Sendable {
    /// Empty for a link to a heading in the same note, as in `#Fase%201`.
    public let path: String
    /// Everything after the first `#`, like `WikiLink.heading`.
    public let heading: String?

    /// Nil for a link with a scheme, such as `https:` or `obsidian:`, which points outside the vault.
    public init?(_ destination: String) {
        guard URL(string: destination)?.scheme == nil else { return nil }
        let (path, heading) = destination[...].splitOnce("#")
        self.path = Self.decoded(path)
        self.heading = heading.map(Self.decoded)
    }

    public var subpath: LinkSubpath? {
        heading.flatMap(LinkSubpath.init)
    }

    /// A stray `%`, as in `100%.md`, leaves the text as written.
    private static func decoded(_ text: Substring) -> String {
        text.removingPercentEncoding ?? String(text)
    }
}
