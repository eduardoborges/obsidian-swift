#if DEBUG
import AppKit
import VaultKit

/// Development only: starts the app in a known state so `scripts/snapshot.sh` can capture the window.
///
/// `OS_VAULT` is the vault folder, which has to sit inside the sandbox container, or `none` for the
/// empty state. Optional: `OS_OPEN` (note path), `OS_MODE` (`source` or `reading`), `OS_APPEARANCE`
/// (`light` or `dark`), `OS_EXPAND` (`all` opens every folder), `OS_CONFLICT` (puts the open note in
/// conflict) and `OS_PRINT_WINDOW` (prints the window number for `screencapture -l`).
enum Snapshot {
    static func configure(_ vault: VaultModel) -> Bool {
        let environment = ProcessInfo.processInfo.environment
        guard let vaultPath = environment["OS_VAULT"] else { return false }

        switch environment["OS_APPEARANCE"] {
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        default: break
        }

        if vaultPath != "none" {
            vault.open(URL(filePath: vaultPath))
        }
        if environment["OS_EXPAND"] == "all" {
            vault.expandedFolders = Set(vault.tree.allFolderPaths)
        }
        if let path = environment["OS_OPEN"], let item = vault.tree.item(atPath: path) {
            vault.reveal(item)
        }
        if environment["OS_MODE"] == "reading" {
            vault.mode = .reading
        }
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
                    print("window=\(window.windowNumber)")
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
