import Foundation

/// Remembers the vault between launches. The sandbox only allows it through a security-scoped bookmark.
enum VaultBookmark {
    private static let key = "vaultBookmark"

    static func save(_ url: URL) throws {
        let data = try url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        UserDefaults.standard.set(data, forKey: key)
    }

    /// The last vault, with access already started. `nil` if there is none or it can't be reached anymore.
    static func restore() -> URL? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }

        var isStale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: .withSecurityScope, relativeTo: nil, bookmarkDataIsStale: &isStale),
              url.startAccessingSecurityScopedResource() else { return nil }

        if isStale {
            try? save(url)
        }
        return url
    }
}
