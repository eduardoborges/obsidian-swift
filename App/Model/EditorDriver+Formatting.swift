#if DEBUG
import AppKit
import VaultKit

extension EditorDriver {
    static let formattingSteps: Set<String> = ["rtoggle", "line", "format", "pasteboard"]

    /// The Format and Edit menu commands `format=NAME` sends, by name.
    private static let formatActions: [String: (Selector, Int)] = [
        "bold": (#selector(MarkdownTextView.formatBold(_:)), 0),
        "italic": (#selector(MarkdownTextView.formatItalic(_:)), 0),
        "strikethrough": (#selector(MarkdownTextView.formatStrikethrough(_:)), 0),
        "highlight": (#selector(MarkdownTextView.formatHighlight(_:)), 0),
        "code": (#selector(MarkdownTextView.formatCode(_:)), 0),
        "link": (#selector(MarkdownTextView.insertMarkdownLink(_:)), 0),
        "h1": (#selector(MarkdownTextView.formatHeading(_:)), 1),
        "h2": (#selector(MarkdownTextView.formatHeading(_:)), 2),
        "h3": (#selector(MarkdownTextView.formatHeading(_:)), 3),
        "h4": (#selector(MarkdownTextView.formatHeading(_:)), 4),
        "h5": (#selector(MarkdownTextView.formatHeading(_:)), 5),
        "h6": (#selector(MarkdownTextView.formatHeading(_:)), 6),
        "body": (#selector(MarkdownTextView.formatHeading(_:)), 0),
        "bullet": (#selector(MarkdownTextView.formatBulletList(_:)), 0),
        "numbered": (#selector(MarkdownTextView.formatNumberedList(_:)), 0),
        "checklist": (#selector(MarkdownTextView.toggleChecklist(_:)), 0),
        "quote": (#selector(MarkdownTextView.formatQuote(_:)), 0),
        "callout": (#selector(MarkdownTextView.insertCallout(_:)), 0),
        "rule": (#selector(MarkdownTextView.insertHorizontalRule(_:)), 0),
        "deleteline": (#selector(MarkdownTextView.deleteLine(_:)), 0),
        "copy": (#selector(NSText.copy(_:)), 0),
        "cut": (#selector(NSText.cut(_:)), 0),
    ]

    /// Steps for tasks, lists and formatting. `rtoggle=TEXT` toggles the task on the first line holding `TEXT`
    /// through reading view's writer, as a click on its box does. `line=TEXT` prints the line of the open note that
    /// holds `TEXT`, as the note's text has it, and the editor's selection. `format=NAME` sends a Format or Edit menu
    /// command down the responder chain, as the menu does, and prints the caret's line and the selection afterwards:
    /// `bold`, `italic`, `strikethrough`, `highlight`, `code`, `link`, `h1` to `h6`, `body`, `bullet`, `numbered`,
    /// `checklist`, `quote`, `callout`, `rule`, `deleteline`, `copy` and `cut`. `pasteboard` prints the pasteboard's
    /// text. Put the caret or selection first with `after=` or `select=`, which also give the editor the keyboard.
    static func driveFormatting(_ command: String, _ argument: String) async -> Bool {
        if command == "format" {
            guard let (action, tag) = formatActions[argument] else {
                print("drive=error unknown format: \(argument)")
                return false
            }
            FormatCommands.send(action, tag: tag)
            try? await Task.sleep(for: .milliseconds(100))
            let editor = (NSApp.keyWindow?.firstResponder as? MarkdownTextView) ?? textView
            guard let editor else {
                print("drive=error no editor")
                return false
            }
            let text = editor.string as NSString
            let selection = editor.selectedRange()
            let line = text.lineRange(for: NSRange(location: min(selection.location, text.length), length: 0))
            print("drive=format \(argument) line=\(text.substring(with: line).trimmingCharacters(in: .newlines).debugDescription) selection=\(selection) undo=\(editor.undoManager?.undoActionName ?? "")")
            return true
        }
        if command == "pasteboard" {
            print("drive=pasteboard \((NSPasteboard.general.string(forType: .string) ?? "").debugDescription)")
            return true
        }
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
