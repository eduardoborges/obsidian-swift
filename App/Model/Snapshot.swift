#if DEBUG
import AppKit
import VaultKit

/// Development only: starts the app in a known state so `scripts/snapshot.sh` can capture the window.
///
/// `OS_VAULT` is the vault folder, which has to sit inside the sandbox container, or `none` for the
/// empty state. Optional: `OS_OPEN` (note path), `OS_MODE` (`editing`, `source` or `reading`),
/// `OS_APPEARANCE` (`light` or `dark`), `OS_EXPAND` (`all` opens every folder), `OS_CONFLICT` (puts the
/// open note in conflict), `OS_QUICK_OPEN` (shows the quick switcher), `OS_BACKLINKS` (`1` shows the
/// inspector on its Backlinks pane, `0` hides it), `OS_PANE` (an `InspectorPane` raw value, like `outline`, shows
/// the inspector on that pane), `OS_PANE_SORT` (`name` or `frequency`, the default, for the Tags and All
/// properties panes), `OS_PANE_FLAT` (`1` lists tags flat), `OS_SEARCH` (types a query in the sidebar search), `OS_SORT` (an
/// `ExplorerSortOrder` raw value, like `byModifiedTime`), `OS_FILTER` (types in the file explorer's filter),
/// `OS_SETTINGS` (`editor`, `files` or `appearance` opens the Settings window on that tab, and its window is the
/// one printed), `OS_KEEP_FONT_SIZE` (`1` reads and keeps the font size and zoom level this Mac stores for the vault,
/// as for a vault the user opened, so a run sees what the run before it stored), `OS_KEEP_FOLDS` (`1` does the same
/// for the notes' folds), `OS_OPENING` (`1` runs the vault's
/// Default file to open over what `OS_OPEN` opened, as a launch does over the window it brings back, and prints what
/// shows then), `OS_LAUNCH_LINK` (a link this app handles, like `obsidian-swift://open?file=Sintaxe`, that runs as if
/// it had launched the app), `OS_DRIVE` (edits to replay, see
/// `EditorDriver`) and `OS_PRINT_WINDOW` (prints the window number for `screencapture -l`). Empty values count as
/// unset.
enum Snapshot {
    static func configure(_ vault: VaultModel) -> Bool {
        let environment = ProcessInfo.processInfo.environment.filter { !$0.value.isEmpty }
        guard let vaultPath = environment["OS_VAULT"] else { return false }

        switch environment["OS_APPEARANCE"] {
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        default: break
        }

        if vaultPath != "none" {
            // A directory URL, ending in a slash like the one the vault's bookmark gives at launch.
            vault.open(URL(filePath: vaultPath, directoryHint: .isDirectory))
            if environment["OS_KEEP_FONT_SIZE"] == "1" {
                vault.restoreAppearance()
            }
            vault.keepsFoldsInSnapshot = environment["OS_KEEP_FOLDS"] == "1"
        }
        if environment["OS_EXPAND"] == "all" {
            vault.expandedFolders = Set(vault.tree.allFolderPaths)
        }
        if let order = environment["OS_SORT"].flatMap(ExplorerSortOrder.init(rawValue:)) {
            vault.sortOrder = order
        }
        if let filter = environment["OS_FILTER"] {
            vault.explorerFilter = filter
        }
        if let path = environment["OS_OPEN"], let item = vault.tree.item(atPath: path) {
            vault.reveal(item)
        }
        switch environment["OS_MODE"] {
        case "reading": vault.mode = .reading
        case "source":
            if vault.openBase != nil { vault.showsBaseSource = true } else { vault.showsMarkdownSource = true }
        default: break
        }
        if let link = environment["OS_LAUNCH_LINK"], let url = URL(string: link) {
            // A check must never send a link to the Obsidian.app this Mac uses.
            if ObsidianLinks.shared.route(url) == .handle {
                vault.waitingLinks?.append(url)
            } else {
                print("drive=error launch link would go to Obsidian.app; use obsidian-swift://")
            }
        }
        if environment["OS_OPENING"] != nil {
            vault.runOpeningBehaviorAtLaunch()
            let alert = vault.errorMessage.map { " alert=\($0)" } ?? ""
            print("drive=opening behavior=\(vault.config.openingBehavior.setting) at=\(vault.selection ?? "none") renaming=\(vault.isRenamingTitle) mode=\(vault.mode)\(alert)")
        }
        if environment["OS_QUICK_OPEN"] != nil {
            vault.isShowingQuickOpen = true
        }
        if let backlinks = environment["OS_BACKLINKS"] {
            vault.showsBacklinks = backlinks == "1"
            if backlinks == "1" { vault.inspectorPane = .backlinks }
        }
        if let pane = environment["OS_PANE"].flatMap(InspectorPane.init(rawValue:)) {
            vault.show(pane)
        }
        // The panes keep their options between runs, so a capture would depend on the last one.
        let paneOrder = environment["OS_PANE_SORT"].flatMap(PaneSortOrder.init(rawValue:)) ?? .frequency
        UserDefaults.standard.set(paneOrder.rawValue, forKey: TagsPane.orderKey)
        UserDefaults.standard.set(paneOrder.rawValue, forKey: AllPropertiesPane.orderKey)
        UserDefaults.standard.set(environment["OS_PANE_FLAT"] != "1", forKey: TagsPane.showsNestedKey)
        if environment["OS_CONFLICT"] != nil, let note = vault.openNote {
            note.text += "\nEdited here."
            try? Data("Edited elsewhere.".utf8).write(to: note.item.url)
            note.saveIfNeeded()
        }

        if environment["OS_PRINT_WINDOW"] != nil {
            Task {
                try? await Task.sleep(for: .seconds(1.5))
                if let window = NSApp.windows.first(where: \.isVisible) {
                    // Same size as the GPUI client's window, so captures line up.
                    window.setFrame(NSRect(origin: window.frame.origin, size: NSSize(width: 1240, height: 800)), display: true)
                    try? await Task.sleep(for: .seconds(0.5))
                    if let script = environment["OS_DRIVE"] {
                        EditorDriver.vault = vault
                        await EditorDriver.run(script)
                        // Autosave waits a second after the last edit.
                        try? await Task.sleep(for: .seconds(1.5))
                    }
                    // The Settings window, which ContentView opens, when OS_SETTINGS asks for it.
                    let settings = NSApp.windows.first { $0.isVisible && $0 !== window }
                    let shown = environment["OS_SETTINGS"] == nil ? window : settings ?? window
                    print("window=\(shown.windowNumber)")
                    fflush(stdout)
                }
            }
        }
        return true
    }
}

private extension [VaultItem] {
    var allFolderPaths: [String] {
        flatMap { item in
            item.kind == .folder ? [item.path] + (item.children ?? []).allFolderPaths : []
        }
    }
}
#endif
