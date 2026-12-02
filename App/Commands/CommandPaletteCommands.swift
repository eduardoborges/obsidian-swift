import AppKit
import SwiftUI

/// View › Command Palette… (⌘P, as in Obsidian), which lists every menu bar command.
struct CommandPaletteCommands: Commands {
    let vault: VaultModel

    var body: some Commands {
        CommandGroup(before: .toolbar) {
            Button(CommandPalette.menuTitle) { vault.toggleCommandPalette() }
                .keyboardShortcut("p")
                .disabled(vault.root == nil || vault.isShowingQuickOpen)
            Divider()
        }
    }
}

extension VaultModel {
    /// Shows the command palette over the window, or closes it when it shows.
    func toggleCommandPalette() {
        guard commandPalette == nil else {
            commandPalette?.close()
            return
        }
        guard !isShowingQuickOpen else { return }
        let window = NSApp.mainWindow ?? NSApp.windows.first { $0.isVisible && $0.canBecomeMain }
        // Waits for the menu item's action to return, so the menu bar isn't rebuilt while it's still sending one. The
        // palette's field takes the keyboard after that.
        DispatchQueue.main.async { [self] in
            guard commandPalette == nil, !isShowingQuickOpen else { return }
            commandPalette = CommandPalette(window: window) { [weak self] in self?.commandPalette = nil }
        }
    }
}
