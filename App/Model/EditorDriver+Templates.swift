#if DEBUG
import AppKit
import VaultKit

extension EditorDriver {
    /// Steps for the Templates plugin, at the caret of the open note, as after `after=TEXT`. `templates` opens
    /// Insert Template's list, `template=NAME` inserts the template with that name as picking it does, and
    /// `insertdate` and `inserttime` run Insert Current Date and Time. Each prints `drive=note` with the note's
    /// text once the editor catches up.
    static func driveTemplates(_ command: String, _ argument: String) async -> Bool {
        guard let vault else {
            print("drive=error no vault")
            return false
        }
        switch command {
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
        print("drive=note \((vault.openNote?.text ?? "none").debugDescription)")
        return true
    }
}
#endif
