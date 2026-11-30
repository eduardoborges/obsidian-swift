import AppKit
import VaultKit

extension VaultModel {
    /// Base › Insert New Base: creates `Untitled.base` where Obsidian's settings put new notes and embeds it at the
    /// caret, on a line of its own, as Obsidian's command does. The embed goes in through the responder chain, so it
    /// lands in whichever editor has the caret and Undo takes it out like typing.
    func insertNewBase() {
        // Without an editor to take the embed, the new file would be left over in the vault.
        guard let root, let note = openNote, let editor = NSApp.keyWindow?.firstResponder as? NSTextView,
              editor.isEditable, !editor.isFieldEditor else {
            NSSound.beep()
            return
        }
        let folder = NewNoteLocation(vault: root).folder(currentFile: note.item.path, in: tree)
        let created: URL
        do {
            created = try BaseFile.createUntitled(in: folder.isEmpty ? root : root.appending(path: folder))
        } catch {
            errorMessage = "Couldn't create the base: \(error.localizedDescription)"
            return
        }
        reloadTree()
        guard let base = tree.item(atPath: folder.isEmpty ? created.lastPathComponent : "\(folder)/\(created.lastPathComponent)") else { return }
        let link = LinkFormatter(resolver: resolver, settings: VaultConfig(vault: root).app).link(to: base, from: note.item.path, isEmbed: true)
        let text = BaseFile.embedInsertion(link, at: editor.selectedRange().location, in: editor.string as NSString)
        NSApp.sendAction(#selector(NSResponder.insertText(_:)), to: nil, from: text)
    }

    /// Opens a base on the view named `view`, as `![[Guias.base#Pagos]]` names it, or on its first view.
    func open(_ base: VaultItem, onView view: String?) {
        open(base, at: nil)
        guard let view, let document = openBase, document.item.path == base.path else { return }
        document.showView(named: view)
    }
}
