#if DEBUG
import AppKit
import VaultKit

extension EditorDriver {
    /// Steps for the Templates plugin, at the caret of the open note, as after `after=TEXT`. `caretafter=TEXT` puts
    /// the caret after the first `TEXT` in whichever editor shows the note, including the source editor, which
    /// `after=` can't reach. `templates` opens Insert Template's list, `template=NAME` inserts the template with that
    /// name as picking it does, and `insertdate` and `inserttime` run Insert Current Date and Time. Each prints
    /// `drive=note` with the note's text and the editor's caret once the editor catches up.
    static func driveTemplates(_ command: String, _ argument: String) async -> Bool {
        guard let vault else {
            print("drive=error no vault")
            return false
        }
        let editor = vault.openNote.flatMap(EditorInsertion.target(for:)) as? NSTextView
        switch command {
        case "caretafter":
            let found = (editor?.string as NSString?)?.range(of: argument)
            guard let editor, let found, found.location != NSNotFound else {
                print("drive=error not found: \(argument)")
                return false
            }
            editor.setSelectedRange(NSRange(location: NSMaxRange(found), length: 0))
            print("drive=caret \(editor.selectedRange().location)")
            return true
        case "templates":
            vault.isChoosingTemplate = true
            try? await Task.sleep(for: .milliseconds(500))
            print("drive=templates \(vault.templates.map(\.path).joined(separator: ", "))")
            return true
        case "template":
            guard let template = vault.templates.first(where: { $0.name == argument }) else {
                print("drive=error no template: \(argument)")
                return false
            }
            vault.insertTemplate(template)
        case "insertdate":
            vault.insertCurrentDate()
        default:
            vault.insertCurrentTime()
        }
        try? await Task.sleep(for: .milliseconds(300))
        print("drive=note \((vault.openNote?.text ?? "none").debugDescription) caret=\(editor?.selectedRange().location ?? -1)")
        return true
    }
}
#endif
