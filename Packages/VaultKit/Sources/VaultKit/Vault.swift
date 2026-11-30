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
    /// Folders first, then files, in Finder order. Skips hidden entries such as `.obsidian`, and files in a format
    /// Obsidian doesn't accept unless `showsUnsupportedFiles` is on, as Obsidian's Detect all file extensions
    /// setting asks. Such a file is left out of the vault, so a link to it doesn't resolve either. Throws when the
    /// vault or one of its folders can't be listed, but not for a folder that goes away mid-scan.
    ///
    /// A symbolic link to a folder is followed, and its files get paths through the link, as in Obsidian. Like
    /// Obsidian, the scan leaves out a link whose folder is inside the vault, holds the vault, or overlaps a folder
    /// an earlier link led to, so no file shows twice and no loop goes on forever. A linked folder that can't be
    /// listed, as one outside the app's sandbox, is left out too.
    public static func scan(_ root: URL, showsUnsupportedFiles: Bool = true) throws -> [VaultItem] {
        try Scan(root: root, showsUnsupportedFiles: showsUnsupportedFiles).items(in: root, pathPrefix: "")
    }

    /// A class, since the folders links lead to are shared by the whole scan.
    private final class Scan {
        let showsUnsupportedFiles: Bool
        /// The vault folder and every folder a followed link leads to, resolved, as path components.
        private var claimedFolders: [[String]]

        init(root: URL, showsUnsupportedFiles: Bool) {
            self.showsUnsupportedFiles = showsUnsupportedFiles
            claimedFolders = [Self.resolvedComponents(root)]
        }

        /// `folder` can be a link to a folder, whose files keep their URLs through the link.
        func items(in folder: URL, pathPrefix: String, isLink: Bool = false) throws -> [VaultItem] {
            // The Foundation call refuses a link, though it lists the folder a link leads through.
            var urls = try FileManager.default.contentsOfDirectory(
                at: isLink ? folder.resolvingSymlinksInPath() : folder,
                includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                options: [.skipsHiddenFiles]
            )
            if isLink {
                urls = urls.map { folder.appending(path: $0.lastPathComponent) }
            }
            // When two links lead to one folder, the first by name wins, whatever order the disk lists them in.
            urls.sort { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }

            let items = try urls.compactMap { url -> VaultItem? in
                let path = pathPrefix + url.lastPathComponent
                let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                let isLink = values?.isSymbolicLink == true
                // A link whose target is gone shows nothing, as in the Finder's sidebar.
                if isLink, !FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) {
                    return nil
                }
                // A link is never a directory itself, so for one this asks about its target.
                let isFolder = isLink ? Self.isFolder(url.resolvingSymlinksInPath()) : values?.isDirectory == true
                if isFolder {
                    if isLink, !claimFolder(of: url) {
                        return nil
                    }
                    do {
                        let children = try items(in: url, pathPrefix: path + "/", isLink: isLink)
                        return VaultItem(url: url, path: path, kind: .folder, children: children)
                    } catch CocoaError.fileReadNoSuchFile {
                        // Moved or deleted since its parent was listed. The scan after that change finds it.
                        return nil
                    } catch where isLink {
                        return nil
                    }
                }
                if !showsUnsupportedFiles, !FileFormat.isAccepted(url.lastPathComponent) {
                    return nil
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

        /// Whether the scan may follow `link`: Obsidian wants a link's folder kept apart from the vault and from
        /// the folders other links lead to, with neither inside the other. When it is, the folder is claimed.
        private func claimFolder(of link: URL) -> Bool {
            let target = Self.resolvedComponents(link)
            let overlaps = claimedFolders.contains { claimed in
                target.starts(with: claimed) || claimed.starts(with: target)
            }
            if !overlaps {
                claimedFolders.append(target)
            }
            return !overlaps
        }

        private static func resolvedComponents(_ url: URL) -> [String] {
            url.standardizedFileURL.resolvingSymlinksInPath().pathComponents
        }

        private static func isFolder(_ url: URL) -> Bool {
            (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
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
