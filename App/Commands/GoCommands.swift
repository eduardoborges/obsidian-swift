import AppKit
import SwiftUI

/// The Go menu: Back and Forward through the files the window opened, with the shortcuts Safari and Finder use,
/// and Follow Link, with Obsidian's shortcut for following the link under the cursor.
struct GoCommands: Commands {
    let vault: VaultModel

    var body: some Commands {
        CommandMenu("Go") {
            Button("Back") { vault.goBack() }
                .keyboardShortcut("[")
                .disabled(!vault.canGoBack || vault.isShowingQuickOpen)
            Button("Forward") { vault.goForward() }
                .keyboardShortcut("]")
                .disabled(!vault.canGoForward || vault.isShowingQuickOpen)
            Divider()
            Button("Follow Link") {
                // Only the visual editor, when it has the keyboard, has a caret on a link to follow.
                if !NSApp.sendAction(#selector(LiveTextView.followLinkAtCaret(_:)), to: nil, from: nil) {
                    NSSound.beep()
                }
            }
            .keyboardShortcut(.return, modifiers: .option)
            .disabled(!canFollowLink)
        }
    }

    private var canFollowLink: Bool {
        vault.openNote != nil && vault.mode == .editing && !vault.showsMarkdownSource && !vault.isShowingQuickOpen
    }
}

extension View {
    /// Also takes Obsidian's shortcuts for Back and Forward, ⌥⌘← and ⌥⌘→, which a menu item can't hold next to
    /// ⌘[ and ⌘].
    func obsidianNavigationKeys(_ vault: VaultModel) -> some View {
        modifier(ObsidianNavigationKeys(vault: vault))
    }
}

private struct ObsidianNavigationKeys: ViewModifier {
    let vault: VaultModel
    @State private var monitor: Any?

    func body(content: Content) -> some View {
        content
            .onAppear {
                monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                    handle(event) ? nil : event
                }
            }
            .onDisappear {
                if let monitor { NSEvent.removeMonitor(monitor) }
                monitor = nil
            }
    }

    /// Whether the key moved through the history. Otherwise the key goes on as usual.
    private func handle(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        guard modifiers == [.command, .option], !vault.isShowingQuickOpen else { return false }
        switch event.keyCode {
        case 123 where vault.canGoBack:
            vault.goBack()
        case 124 where vault.canGoForward:
            vault.goForward()
        default:
            return false
        }
        return true
    }
}
