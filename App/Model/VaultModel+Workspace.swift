import Foundation
import VaultKit

/// What a vault's window showed: the selected file, editing or reading, the open folders and how the sidebar
/// sorts and follows files. The next launch opens the vault the same way. It lives in the user defaults under the vault folder's path, since Obsidian's
/// `.obsidian/workspace.json` belongs to Obsidian.app and the app never writes it.
struct Workspace: Equatable {
    var selection: String?
    var mode: NoteMode
    var expandedFolders: [String]
    var sortOrder: ExplorerSortOrder
    var autoRevealsActiveFile: Bool

    private static let key = "workspace"

    init(selection: String?, mode: NoteMode, expandedFolders: [String], sortOrder: ExplorerSortOrder, autoRevealsActiveFile: Bool) {
        self.selection = selection
        self.mode = mode
        self.expandedFolders = expandedFolders
        self.sortOrder = sortOrder
        self.autoRevealsActiveFile = autoRevealsActiveFile
    }

    /// Nil when the vault has none stored yet.
    init?(storedFor vault: URL) {
        guard let stored = UserDefaults.standard.dictionary(forKey: Self.key)?[vault.path(percentEncoded: false)] as? [String: Any] else {
            return nil
        }
        selection = stored["selection"] as? String
        mode = stored["mode"] as? String == "reading" ? .reading : .editing
        expandedFolders = stored["expandedFolders"] as? [String] ?? []
        sortOrder = (stored["sortOrder"] as? String).flatMap(ExplorerSortOrder.init) ?? .alphabetical
        autoRevealsActiveFile = stored["autoReveal"] as? Bool ?? false
    }

    func store(for vault: URL) {
        var byVault = UserDefaults.standard.dictionary(forKey: Self.key) ?? [:]
        var stored: [String: Any] = [
            "mode": mode == .reading ? "reading" : "editing",
            "expandedFolders": expandedFolders,
            "sortOrder": sortOrder.rawValue,
            "autoReveal": autoRevealsActiveFile,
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
        guard let root, hasReadVault else { return }
        if let saved = Workspace(storedFor: root) {
            expandedFolders = Set(saved.expandedFolders.filter { tree.item(atPath: $0)?.kind == .folder })
            sortOrder = saved.sortOrder
            autoRevealsActiveFile = saved.autoRevealsActiveFile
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

    /// Opens what the vault's Default file to open setting asks for, over the window `restoreWorkspace` brought
    /// back, as Obsidian does once a vault's layout loads.
    func runOpeningBehavior() {
        guard hasReadVault else { return }
        switch config.openingBehavior.action(in: tree, corePlugins: config.corePlugins, openNoteText: openNote?.text) {
        case .none:
            break
        case .createNote:
            createNote()
        case .openDailyNote:
            openDailyNote()
        case .open(let path):
            pendingFocus = path
            selection = path
        }
    }

    /// `runOpeningBehavior` for the vault that opens at launch. A link that launched the app opens what it names
    /// instead, as in Obsidian.
    func runOpeningBehaviorAtLaunch() {
        let launchedByLink = (waitingLinks ?? []).contains { ObsidianLinks.shared.route($0) == .handle }
        if !launchedByLink {
            runOpeningBehavior()
        }
    }

    func saveWorkspace() {
        guard keepsWorkspace, let root else { return }
        Workspace(
            selection: selection, mode: mode, expandedFolders: expandedFolders.sorted(),
            sortOrder: sortOrder, autoRevealsActiveFile: autoRevealsActiveFile
        ).store(for: root)
    }
}
