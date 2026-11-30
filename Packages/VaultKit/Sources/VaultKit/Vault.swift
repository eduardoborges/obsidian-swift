import Foundation

public struct VaultItem: Identifiable, Hashable, Sendable {
    public enum Kind: Sendable {
        /// `base` is an Obsidian base: a `.base` file that shows notes as a table. `canvas` is a `.canvas`
        /// file, a board of cards in the JSON Canvas format.
        case folder, note, base, canvas, attachment
    }

    public let url: URL
    /// Path relative to the vault root, always "/" separated: `Áreas/Saúde/Treino.md`.
    public let path: String
    public let kind: Kind
    /// `nil` for files, so `OutlineGroup` shows no disclosure arrow.
    public var children: [VaultItem]?

    public var id: String { path }

    public var name: String {
        kind == .note || kind == .base || kind == .canvas
            ? url.deletingPathExtension().lastPathComponent : url.lastPathComponent
    }
}

public enum VaultScanner {
    /// Folders first, then files, in Finder order. Skips hidden entries such as `.obsidian`. Throws when the
    /// vault or one of its folders can't be listed, but not for a folder that goes away mid-scan.
    public static func scan(_ root: URL) throws -> [VaultItem] {
        try items(in: root, pathPrefix: "")
    }

    private static func items(in folder: URL, pathPrefix: String) throws -> [VaultItem] {
        let urls = try FileManager.default.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )

        let items = try urls.compactMap { url -> VaultItem? in
            let path = pathPrefix + url.lastPathComponent
            let isFolder = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
            if isFolder {
                do {
                    let children = try items(in: url, pathPrefix: path + "/")
                    return VaultItem(url: url, path: path, kind: .folder, children: children)
                } catch CocoaError.fileReadNoSuchFile {
                    // Moved or deleted since its parent was listed. The scan after that change finds it.
                    return nil
                }
            }
            let kind: VaultItem.Kind = switch url.pathExtension.lowercased() {
            case "md": .note
            case "base": .base
            case "canvas": .canvas
            default: .attachment
            }
            return VaultItem(url: url, path: path, kind: kind, children: nil)
        }

        return items.sorted { lhs, rhs in
            if (lhs.kind == .folder) != (rhs.kind == .folder) {
                return lhs.kind == .folder
            }
            return lhs.url.lastPathComponent.localizedStandardCompare(rhs.url.lastPathComponent) == .orderedAscending
        }
    }
}

extension Array where Element == VaultItem {
    public var allFiles: [VaultItem] {
        flatMap { item in
            item.kind == .folder ? (item.children ?? []).allFiles : [item]
        }
    }

    public func item(atPath path: String) -> VaultItem? {
        for item in self {
            if item.path == path { return item }
            if path.hasPrefix(item.path + "/"), let match = item.children?.item(atPath: path) {
                return match
            }
        }
        return nil
    }

    /// `path` with its folders spelled as they are on disk, where a folder of that name exists. The Mac's file
    /// system ignores case, so a file written to `projetos/Nota.md` lands in `Projetos`, and only this spelling
    /// finds it in the tree afterwards. The file's own name, and folders that don't exist yet, stay as given.
    public func spelledOnDisk(_ path: String) -> String {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        var items = self
        var spelled: [String] = []
        for part in parts.dropLast() {
            let key = LinkResolver.normalized(part)
            guard let folder = items.first(where: { $0.kind == .folder && LinkResolver.normalized($0.url.lastPathComponent) == key }) else {
                break
            }
            spelled.append(folder.url.lastPathComponent)
            items = folder.children ?? []
        }
        return (spelled + parts.dropFirst(spelled.count)).joined(separator: "/")
    }
}
