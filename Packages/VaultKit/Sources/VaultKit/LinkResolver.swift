import Foundation

/// Finds the file a link points to, the way Obsidian does.
public struct LinkResolver: Sendable {
    private struct Entry: Sendable {
        let file: VaultItem
        /// The path as links write it: notes without `.md`, attachments with their extension.
        let linkPath: String
        let fullPath: String
    }

    /// Shortest paths first, so the first match is the one Obsidian picks.
    private let entries: [Entry]

    public init(tree: [VaultItem]) {
        entries = tree.allFiles
            .sorted { $0.path.count < $1.path.count }
            .map { file in
                let linkPath = file.kind == .note ? String(file.path.dropLast(3)) : file.path
                return Entry(file: file, linkPath: Self.normalized(linkPath), fullPath: Self.normalized(file.path))
            }
    }

    /// `[[Treino]]`, `[[Saúde/Treino]]` or `[[grafico-cargas.png]]`. With several matches the shortest path wins.
    public func resolve(_ link: WikiLink) -> VaultItem? {
        let target = Self.normalized(link.target)
        guard !target.isEmpty else { return nil }

        let suffix = "/" + target
        return entries.first { entry in
            entry.linkPath == target || entry.fullPath == target
                || entry.linkPath.hasSuffix(suffix) || entry.fullPath.hasSuffix(suffix)
        }?.file
    }

    /// A Markdown link such as `Projetos/Roteiro%20do%20app.md`, relative to the note's folder or to the vault root.
    public func resolve(markdownPath: String, from notePath: String) -> VaultItem? {
        guard URL(string: markdownPath)?.scheme == nil,
              let decoded = markdownPath.removingPercentEncoding else { return nil }

        let noteFolder = notePath.split(separator: "/").dropLast().joined(separator: "/")
        let candidates = noteFolder.isEmpty ? [decoded] : [noteFolder + "/" + decoded, decoded]
        for candidate in candidates.map(Self.normalized) {
            if let entry = entries.first(where: { $0.fullPath == candidate }) {
                return entry.file
            }
        }
        return nil
    }

    /// Obsidian matches links case-insensitively. Names are NFC-normalized too, since file
    /// names on disk can be decomposed.
    static func normalized(_ name: String) -> String {
        name.precomposedStringWithCanonicalMapping.lowercased()
    }
}
