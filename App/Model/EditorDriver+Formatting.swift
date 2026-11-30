#if DEBUG
import AppKit
import VaultKit

extension EditorDriver {
    static let formattingSteps: Set<String> = ["rtoggle", "line"]

    /// Steps for tasks, lists and formatting. `rtoggle=TEXT` toggles the task on the first line holding `TEXT`
    /// through reading view's writer, as a click on its box does. `line=TEXT` prints the line of the open note that
    /// holds `TEXT`, as the note's text has it, and the editor's selection.
    static func driveFormatting(_ command: String, _ argument: String) async -> Bool {
        guard let note = vault?.openNote else {
            print("drive=error no note")
            return false
        }
        let text = note.text as NSString
        let found = text.range(of: argument)
        guard found.location != NSNotFound else {
            print("drive=error not found: \(argument)")
            return false
        }
        switch command {
        case "rtoggle":
            guard let writer = readingWriter else {
                print("drive=error no reading view")
                return false
            }
            let line = text.substring(to: found.location).count { $0 == "\n" }
            writer.toggleTask(atLine: line)
            try? await Task.sleep(for: .milliseconds(150))
        case "line":
            break
        default:
            return false
        }
        let current = note.text as NSString
        let line = current.lineRange(for: NSRange(location: min(found.location, current.length), length: 0))
        let selection = textView.map { "\($0.selectedRange())" } ?? "none"
        print("drive=line \(current.substring(with: line).trimmingCharacters(in: .newlines).debugDescription) selection=\(selection)")
        return true
    }
}
#endif
