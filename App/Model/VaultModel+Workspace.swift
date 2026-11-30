import Foundation

/// What a vault's window showed: the selected file, editing or reading, and the open folders. The next launch
/// opens the vault the same way. It lives in the user defaults under the vault folder's path, since Obsidian's
/// `.obsidian/workspace.json` belongs to Obsidian.app and the app never writes it.
struct Workspace: Equatable {
    var selection: String?
    var mode: NoteMode
    var expandedFolders: [String]

    private static let key = "workspace"

    init(selection: String?, mode: NoteMode, expandedFolders: [String]) {
        self.selection = selection
        self.mode = mode
        self.expandedFolders = expandedFolders
    }

    /// Nil when the vault has none stored yet.
    init?(storedFor vault: URL) {
        guard let stored = UserDefaults.standard.dictionary(forKey: Self.key)?[vault.path(percentEncoded: false)] as? [String: Any] else {
            return nil
        }
        selection = stored["selection"] as? String
        mode = stored["mode"] as? String == "reading" ? .reading : .editing
        expandedFolders = stored["expandedFolders"] as? [String] ?? []
    }

    func store(for vault: URL) {
        var byVault = UserDefaults.standard.dictionary(forKey: Self.key) ?? [:]
        var stored: [String: Any] = [
            "mode": mode == .reading ? "reading" : "editing",
            "expandedFolders": expandedFolders,
        ]
        stored["selection"] = selection
        byVault[vault.path(percentEncoded: false)] = stored
        UserDefaults.standard.set(byVault, forKey: Self.key)
    }
}

extension VaultModel {
    /// Shows the vault as its window was last time, and from then on keeps what it shows. Only a vault the user
    /// opened calls this, so the window `Snapshot` sets up neither reads nor changes what's stored.
    func restoreWorkspace() {
        // A vault that couldn't be read would store an empty window over the one it had.
        guard let root, !tree.isEmpty else { return }
        if let saved = Workspace(storedFor: root) {
            expandedFolders = Set(saved.expandedFolders.filter { tree.item(atPath: $0)?.kind == .folder })
            mode = saved.mode
            // Not `reveal`, which would open the folders around the file that were left closed.
            if let path = saved.selection, let item = tree.item(atPath: path) {
                if item.kind != .folder {
                    pendingFocus = item.path
                }
                selection = item.path
            }
        }
        keepsWorkspace = true
        saveWorkspace()
    }

    func saveWorkspace() {
        guard keepsWorkspace, let root else { return }
        Workspace(selection: selection, mode: mode, expandedFolders: expandedFolders.sorted()).store(for: root)
    }
}
