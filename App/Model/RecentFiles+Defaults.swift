import Foundation
import VaultKit

/// Each vault's recent files, kept in the user defaults under the vault folder's path.
extension RecentFiles {
    private static let key = "recentFiles"

    init(storedFor vault: URL) {
        let stored = UserDefaults.standard.dictionary(forKey: Self.key)?[vault.path(percentEncoded: false)] as? [String]
        self.init(paths: stored ?? [])
    }

    func store(for vault: URL) {
        var byVault = UserDefaults.standard.dictionary(forKey: Self.key) ?? [:]
        byVault[vault.path(percentEncoded: false)] = paths
        UserDefaults.standard.set(byVault, forKey: Self.key)
    }
}
