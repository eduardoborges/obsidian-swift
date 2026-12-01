#if DEBUG
import AppKit
import VaultKit

extension EditorDriver {
    static let appearanceSteps: Set<String> = ["fontsize", "fontat", "zoomkey"]

    /// Steps for Appearance › Font size and the note zoom. `fontsize` prints the vault's size, the one this Mac stores
    /// for the vault (`none` when it stores none), the zoom level and the one stored, and the size the editor styles
    /// its text at. `fontsize=N` sets the size the way the Settings window's slider does, `fontsize=in` and `out` the
    /// way View › Increase Font Size and Decrease Font Size do, and `fontsize=forget` drops the stored size and zoom
    /// level, so the next run starts from the defaults. Each prints as `fontsize` does. `fontat=TEXT` prints the size
    /// of the editor's font at the first `TEXT`. `zoomkey=in`, `out` and `reset` run the menu bar item that ⌘+, ⌘- or
    /// ⌘0 reaches, and print its title and whether it was enabled, and `zoomkey=equals` sends ⌘= through the app's
    /// event queue, as the keyboard does.
    static func driveAppearance(_ command: String, _ argument: String) async -> Bool {
        guard let vault, let root = vault.root else {
            print("drive=error no vault")
            return false
        }
        switch command {
        case "fontsize":
            switch argument {
            case "": break
            case "in": vault.increaseFontSize()
            case "out": vault.decreaseFontSize()
            case "forget":
                for key in ["fontSize", "zoomLevel"] {
                    var byVault = UserDefaults.standard.dictionary(forKey: key) ?? [:]
                    byVault[root.path(percentEncoded: false)] = nil
                    UserDefaults.standard.set(byVault, forKey: key)
                }
            default:
                guard let size = Double(argument) else {
                    print("drive=error bad font size: \(argument)")
                    return false
                }
                vault.setFontSize(size)
            }
            // The editor restyles when SwiftUI hands it the new size.
            try? await Task.sleep(for: .milliseconds(300))
            printFontSize(vault, root: root)
        case "fontat":
            guard let textView, let storage = textView.textStorage else {
                print("drive=error no editor")
                return false
            }
            let found = (storage.string as NSString).range(of: argument)
            guard found.location != NSNotFound else {
                print("drive=error not found: \(argument)")
                return false
            }
            let font = storage.attribute(.font, at: found.location, effectiveRange: nil) as? NSFont
            print("drive=fontat \(argument.debugDescription) size=\(font.map { "\($0.pointSize)" } ?? "none")")
        case "zoomkey":
            if argument == "equals" {
                guard let window = textView?.window ?? NSApp.windows.first(where: \.isVisible) else {
                    print("drive=error no window")
                    return false
                }
                for type in [NSEvent.EventType.keyDown, .keyUp] {
                    if let event = NSEvent.keyEvent(
                        with: type, location: .zero, modifierFlags: .command, timestamp: ProcessInfo.processInfo.systemUptime,
                        windowNumber: window.windowNumber, context: nil, characters: "=", charactersIgnoringModifiers: "=",
                        isARepeat: false, keyCode: 24
                    ) {
                        NSApp.postEvent(event, atStart: false)
                    }
                }
                try? await Task.sleep(for: .milliseconds(400))
                printFontSize(vault, root: root)
                return true
            }
            let keys = ["in": "+", "out": "-", "reset": "0"]
            guard let key = keys[argument] else {
                print("drive=error no zoom key: \(argument)")
                return false
            }
            refreshMenuBar()
            guard let item = menuItems(withShortcut: key, .command).first, let menu = item.menu else {
                print("drive=zoomkey \(argument) item=none")
                return true
            }
            menu.update()
            if item.isEnabled {
                menu.performActionForItem(at: menu.index(of: item))
            }
            try? await Task.sleep(for: .milliseconds(300))
            print("drive=zoomkey \(argument) item=\(item.title.debugDescription) \(item.isEnabled ? "enabled" : "disabled")")
            printFontSize(vault, root: root)
        default:
            return false
        }
        return true
    }

    private static func printFontSize(_ vault: VaultModel, root: URL) {
        func stored(_ key: String) -> String {
            (UserDefaults.standard.dictionary(forKey: key)?[root.path(percentEncoded: false)] as? NSNumber).map { "\($0.doubleValue)" } ?? "none"
        }
        let editor = (textView?.layoutManager as? LiveLayoutManager)?.typography.bodySize
        print("drive=fontsize size=\(vault.fontSize) stored=\(stored("fontSize")) zoom=\(vault.zoomLevel) storedzoom=\(stored("zoomLevel")) editor=\(editor.map { "\($0)" } ?? "none")")
    }
}
#endif
