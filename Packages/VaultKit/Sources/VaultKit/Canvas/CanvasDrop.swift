import Foundation

/// What a URL dropped on a canvas turns into.
public enum CanvasDrop: Equatable, Sendable {
    /// A file in the vault, by its vault path, which gets a card as it is.
    case vaultFile(String)
    /// A folder in the vault, whose files get cards. `""` is the vault folder itself.
    case vaultFolder(String)
    /// A file from outside the vault, which is copied in first.
    case outsideFile(URL)
    /// A folder from outside the vault. It isn't copied, since it could hold any number of files.
    case outsideFolder(URL)
    /// A web page's address, dragged from a browser.
    case webPage(String)

    /// Sorts what was dropped. `isFolder` says whether a file URL names a folder. Addresses other than web
    /// pages are left out.
    public static func sort(_ urls: [URL], vaultRoot root: URL, isFolder: (URL) -> Bool) -> [CanvasDrop] {
        urls.compactMap { url in
            guard url.isFileURL else {
                guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return nil }
                return .webPage(url.absoluteString)
            }
            let folder = isFolder(url)
            if let path = vaultPath(of: url, root: root) {
                return folder ? .vaultFolder(path) : .vaultFile(path)
            }
            return folder ? .outsideFolder(url) : .outsideFile(url)
        }
    }

    /// The path of `url` inside the vault at `root`, as the vault's tree writes it, `""` for the root itself,
    /// or `nil` for a URL outside the vault.
    ///
    /// Paths are compared a folder at a time, so a root picked in a panel or restored from a bookmark, which
    /// ends in `/`, matches as well as one without. When the plain paths don't match, symlinks are resolved on
    /// both sides, as for a vault under `/tmp`, which is `/private/tmp`.
    public static func vaultPath(of url: URL, root: URL) -> String? {
        if let path = relativePath(of: url.standardizedFileURL, root: root.standardizedFileURL) {
            return path
        }
        return relativePath(of: url.standardizedFileURL.resolvingSymlinksInPath(), root: root.standardizedFileURL.resolvingSymlinksInPath())
    }

    private static func relativePath(of url: URL, root: URL) -> String? {
        let rootComponents = root.pathComponents
        let components = url.pathComponents
        guard components.count >= rootComponents.count, Array(components.prefix(rootComponents.count)) == rootComponents else {
            return nil
        }
        return components.dropFirst(rootComponents.count).joined(separator: "/")
    }
}
