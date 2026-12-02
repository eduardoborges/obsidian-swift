#if DEBUG
import AppKit

extension EditorDriver {
    static let renameSteps: Set = ["renaming"]

    /// `renaming` prints where a rename is going on: the sidebar row being renamed in place, whether the rename
    /// popover under the window's title shows, a File › Rename request the inline title hasn't answered yet, and
    /// whether the note on screen shows its top, where File › Rename can use the title. Run it after
    /// `filemenu=Rename`. `renaming=list` first runs File › Rename as it runs while the file list has the keyboard.
    /// Under scripts/snapshot.sh the File menu never sees the list with the keyboard, even after `cmdclick`.
    static func driveRename(_ command: String, _ argument: String) async -> Bool {
        guard let vault else {
            print("drive=error no vault")
            return false
        }
        if argument == "list" {
            vault.renameSelection(inSidebar: true)
            try? await Task.sleep(for: .milliseconds(300))
        }
        let top = inlineTitleView.map { String($0.isScrolledToTop) } ?? "none"
        let (row, request) = (vault.renamingPath ?? "none", vault.pendingTitleRename ?? "none")
        print("drive=renaming row=\(row) popover=\(vault.isRenamingTitle) request=\(request) top=\(top)")
        return true
    }
}
#endif
