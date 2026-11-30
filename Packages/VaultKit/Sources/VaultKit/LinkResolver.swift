import Foundation

/// Finds the file a link points to, the way Obsidian does.
public struct LinkResolver: Sendable {
    private struct Entry: Sendable {
        let file: VaultItem
        /// The path as links write it: notes without `.md`, attachments with their extension.
        let linkPath: String
        let fullPath: String
    }

    /// Keyed by the file name in `linkPath` and in `fullPath`, since a link that matches a file ends with
    /// one of them. Backlinks resolve every link in the vault, and checking every file for each link would
    /// take about 60 ms on an 800-file vault. Shortest paths first, so the first match is the one Obsidian picks.
    private let entriesByName: [String: [Entry]]
    private let entriesByPath: [String: Entry]

    public init(tree: [VaultItem]) {
        let entries = tree.allFiles
            .sorted { $0.path.count < $1.path.count }
            .map { file in
                let linkPath = file.kind == .note ? String(file.path.dropLast(3)) : file.path
                return Entry(file: file, linkPath: Self.normalized(linkPath), fullPath: Self.normalized(file.path))
            }
        var entriesByName: [String: [Entry]] = [:]
        for entry in entries {
            for name in Set([Self.fileName(in: entry.linkPath), Self.fileName(in: entry.fullPath)]) {
                entriesByName[name, default: []].append(entry)
            }
        }
        self.entriesByName = entriesByName
        entriesByPath = Dictionary(entries.map { ($0.fullPath, $0) }) { shorter, _ in shorter }
    }

    /// `[[Treino]]`, `[[Saúde/Treino]]` or `[[grafico-cargas.png]]`. With several matches the shortest path wins.
    public func resolve(_ link: WikiLink) -> VaultItem? {
        let target = Self.normalized(link.target)
        guard !target.isEmpty else { return nil }

        let suffix = "/" + target
        return entriesByName[Self.fileName(in: target)]?.first { entry in
            entry.linkPath == target || entry.fullPath == target
                || entry.linkPath.hasSuffix(suffix) || entry.fullPath.hasSuffix(suffix)
        }?.file
    }

    /// A Markdown link such as `Projetos/Roteiro%20do%20app.md`, relative to the note's folder or to the vault root.
    /// A heading after `#` doesn't change the file.
    public func resolve(markdownPath: String, from notePath: String) -> VaultItem? {
        let (path, _) = markdownPath[...].splitOnce("#")
        guard URL(string: markdownPath)?.scheme == nil,
              let decoded = path.removingPercentEncoding else { return nil }

        let noteFolder = notePath.split(separator: "/").dropLast().joined(separator: "/")
        let candidates = noteFolder.isEmpty ? [decoded] : [noteFolder + "/" + decoded, decoded]
        for candidate in candidates.map(Self.normalized) {
            if let entry = entriesByPath[candidate] {
                return entry.file
            }
        }
        return nil
    }

    /// What a wikilink to `file` writes: its name, or its path when another file with the same name wins.
    public func linkTarget(for file: VaultItem) -> String {
        let name = file.kind == .note ? file.name : file.url.lastPathComponent
        if resolve(WikiLink(target: name))?.path == file.path {
            return name
        }
        return file.kind == .note ? String(file.path.dropLast(3)) : file.path
    }

    /// The file a link from the index points to. `notePath` is the note that holds the link, which
    /// Markdown links are relative to.
    public func resolve(_ link: IndexedLink, from notePath: String) -> VaultItem? {
        switch link.source {
        case .wikiLink, .property: resolve(WikiLink(target: link.target, heading: link.subpath))
        case .markdownLink: resolve(markdownPath: link.target, from: notePath)
        }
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
}
