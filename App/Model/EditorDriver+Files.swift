#if DEBUG
import AppKit
import VaultKit

extension EditorDriver {
    /// Steps for renaming, moving and deleting, through the same `VaultModel` methods the menus use.
    /// `rename=PATH>NAME` renames a file or folder, `move=PATH>FOLDER` moves it (an empty `FOLDER` is the vault
    /// folder), `delete=PATH` deletes it, asking first when the vault says so, and `newfolder` creates a folder
    /// next to the selection. `confirmdelete` answers the question with Delete, and `confirmdelete=stop` ticks
    /// Don't ask again first. `links=update` or `links=skip` answers Update links in N files?, which a vault
    /// that always updates links only asks when the app runs with `OS_ASK_LINKS=1`. `renamerow=PATH` starts
    /// renaming a sidebar row in place, `renametitle` opens the rename popover under the title and
    /// `moveto=PATH` opens Move To… for a file, and `moveto=` with no path opens it for the picked rows.
    /// `drop=PATH>FOLDER` drops the file's URL on a folder row, as a drag from the sidebar does,
    /// `drop=PATH,PATH>FOLDER` drops several, and `drop=/ABSOLUTE/PATH>FOLDER` drops a file from anywhere, which a
    /// folder outside the vault can't give.
    /// For the rows picked in the sidebar, `deletepicked` runs File › Delete (⌘⌫), `movepicked=FOLDER` moves them as
    /// Move To… does, and `groupselection` runs New Folder with Selection. Each prints `drive=files …` with what the
    /// window shows, what it asks and `scans=`, how many times the vault was scanned on the main thread so far.
    static func driveFiles(_ command: String, _ argument: String) async -> Bool {
        guard let vault else {
            print("drive=error no vault")
            return false
        }
        let (path, rest) = argument.splitOnce(">")
        let item = vault.tree.item(atPath: path)
        switch command {
        case "rename", "move", "delete", "renamerow", "moveto" where !argument.isEmpty:
            guard let item else {
                print("drive=error no file: \(path)")
                return false
            }
            switch command {
            case "rename": await vault.rename(item, to: rest)
            case "move": await vault.move(item, toFolder: rest)
            case "delete": vault.requestDelete(item)
            case "renamerow": vault.renamingPath = item.path
            default: vault.moveRequest = MoveRequest(items: [item])
            }
        case "drop":
            let urls = path.split(separator: ",").map(String.init).map { path in
                path.hasPrefix("/") ? URL(filePath: path) : vault.tree.item(atPath: path)?.url
            }
            guard !urls.contains(nil) else {
                print("drive=error no file: \(path)")
                return false
            }
            print("drive=drop accepted=\(vault.moveDropped(urls.compactMap(\.self), toFolder: rest))")
        case "moveto" where argument.isEmpty:
            vault.moveRequest = MoveRequest(items: vault.pickedItems)
        case "deletepicked":
            vault.requestDelete(vault.pickedItems)
        case "movepicked":
            await vault.move(vault.pickedItems, toFolder: argument)
        case "groupselection":
            await vault.createFolder(holding: vault.pickedItems)
        case "newfolder":
            vault.createFolder()
        case "renametitle":
            vault.isRenamingTitle = true
        case "confirmdelete":
            guard let deletion = vault.pendingDeletion else {
                print("drive=error no deletion to confirm")
                return false
            }
            vault.delete(deletion.items, stopsAsking: argument == "stop")
        case "links":
            guard let request = vault.pendingLinkUpdate else {
                print("drive=error no link update to answer")
                return false
            }
            if argument == "update" {
                vault.apply(request)
            } else {
                vault.pendingLinkUpdate = nil
            }
        default:
            return false
        }
        // The index and the views catch up a few turns of the main queue later.
        try? await Task.sleep(for: .milliseconds(600))
        printFiles(vault)
        return true
    }

    private static func printFiles(_ vault: VaultModel) {
        let asks = [
            vault.pendingDeletion.map { "delete \($0.items.map(\.path).joined(separator: ", "))" },
            vault.pendingLinkUpdate.map { "update \($0.linkCount) links in \($0.fileCount) files" },
            vault.errorMessage.map { "error \($0)" },
        ].compactMap(\.self)
        print("drive=files selection=\(vault.selection ?? "none") picked=\(vault.pickedItems.map(\.path)) open=\(vault.openNote?.item.path ?? "none") dirty=\(vault.openNote?.isDirty ?? false) history=\(vault.history.back.map(\.path)) expanded=\(vault.expandedFolders.sorted()) renaming=\(vault.renamingPath ?? "none") scans=\(vault.mainThreadScans) asks=\(asks)")
    }
}

private extension String {
    func splitOnce(_ separator: Character) -> (String, String) {
        guard let index = firstIndex(of: separator) else { return (self, "") }
        return (String(self[..<index]), String(self[self.index(after: index)...]))
    }
}
#endif
