#if DEBUG
import AppKit

extension EditorDriver {
    static let notionSteps: Set<String> = ["returnmenu"]

    /// Steps for the Notion-style touches. `returnmenu` prints the menu bar items ⌘↩ reaches and whether each is
    /// enabled. Under scripts/snapshot.sh no window is key, so the item's action can't reach the editor;
    /// `format=checklist` runs the same command.
    static func driveNotion(_ command: String, _ argument: String) async -> Bool {
        switch command {
        case "returnmenu":
            refreshMenuBar()
            let items = menuItems(withShortcut: "\r", [.command])
            items.forEach { $0.menu?.update() }
            let described = items.map { "\($0.title.debugDescription) \($0.isEnabled ? "enabled" : "disabled")" }
            print("drive=returnmenu \(described.isEmpty ? "none" : described.joined(separator: ", "))")
        default:
            return false
        }
        return true
    }
}
#endif
