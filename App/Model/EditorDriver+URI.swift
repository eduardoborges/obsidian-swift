#if DEBUG
import AppKit
import VaultKit

extension EditorDriver {
    /// Steps for `obsidian://` links. `uri=LINK` runs a link in the app as a click in a note does, and
    /// `incoming=LINK` as if another app opened it, so an `obsidian://` link goes on to Obsidian.app unless this
    /// app is its default. Use `obsidian-swift://` to test the handler while Obsidian.app keeps `obsidian://`.
    /// `route=LINK` prints where an incoming link would go without opening it, and `daily` and `unique` run File ›
    /// Open Today's Daily Note and New Unique Note. Each prints
    /// `drive=uri at PATH mode=MODE` with what the window shows, and any alert.
    static func driveURI(_ command: String, _ argument: String) async -> Bool {
        guard let vault else {
            print("drive=error no vault")
            return false
        }
        switch command {
        case "route":
            guard let url = URL(string: argument) else {
                print("drive=error bad link: \(argument)")
                return false
            }
            print("drive=route \(ObsidianLinks.shared.route(url) == .forward ? "forward" : "handle")")
            return true
        case "daily":
            vault.openDailyNote()
        case "unique":
            vault.createUniqueNote()
        case "incoming":
            guard let url = URL(string: argument) else {
                print("drive=error bad link: \(argument)")
                return false
            }
            vault.openIncoming(url)
        default:
            vault.run(argument)
        }
        // The note opens and scrolls a few turns of the main queue later.
        try? await Task.sleep(for: .milliseconds(800))
        printURIState(vault)
        return true
    }

    static func printURIState(_ vault: VaultModel) {
        let anchor = vault.history.current?.subpath.map { "#" + $0.displayText } ?? ""
        let mode = vault.mode == .editing ? "editing" : "reading"
        let alert = vault.errorMessage.map { " alert=\($0)" } ?? ""
        print("drive=uri at \(vault.selection ?? "none")\(anchor) mode=\(mode)\(alert)")
    }
}
#endif
