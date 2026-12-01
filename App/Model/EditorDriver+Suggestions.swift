#if DEBUG
import AppKit

/// What the suggestion steps read from the editors' suggester and the properties panel's alike.
@MainActor
protocol DebugSuggester: AnyObject {
    var isUpToDate: Bool { get }
    var debugSummary: String { get }
    func pick(_ index: Int)
    func debugHover(over index: Int, moved: Bool)
}

extension LinkSuggester: DebugSuggester {}
extension PropertySuggester: DebugSuggester {}

extension EditorDriver {
    /// Steps for the link and tag suggestions, in the visual editor, the source editor or a property's field. Type
    /// `[[` or `#` with `type=`, or with `ftype=` in the field that has the keyboard (see `propfocus=KEY`), to open
    /// them. `suggest` waits for the rows to catch up with the text, then prints the list: the field it's for, the
    /// context, whether the panel shows, the selected row, each row's title, detail and badge, the hint keys, the
    /// panel's frame on screen and what VoiceOver was last told, which comes 600 ms after typing pauses. `suggestpick=N`
    /// clicks row `N`, counted from 0. `suggesthover=N` acts as if the pointer came over row `N` without moving, as
    /// when rows slide under it, and `suggesthover=N,moved` as if the mouse had just moved there. `key=down`,
    /// `key=up`, `key=return`, `key=tab` and `key=escape` reach the list through the editor or the field, as the
    /// keyboard does.
    static func driveSuggestions(_ command: String, _ argument: String) async -> Bool {
        if command == "ftype" {
            return await typeInField(argument)
        }
        guard let suggester = fieldSuggester ?? noteSuggester else {
            print("drive=error no editor")
            return false
        }
        for _ in 0..<60 where !suggester.isUpToDate {
            try? await Task.sleep(for: .milliseconds(50))
        }
        switch command {
        case "suggest":
            print("drive=suggest \(suggester.debugSummary)")
        case "suggestpick":
            suggester.pick(Int(argument) ?? 0)
            try? await Task.sleep(for: .milliseconds(150))
            print("drive=suggestpick \(suggester.debugSummary)")
        case "suggesthover":
            let parts = argument.split(separator: ",")
            suggester.debugHover(over: parts.first.flatMap { Int($0) } ?? 0, moved: parts.dropFirst().contains("moved"))
            print("drive=suggesthover \(suggester.debugSummary)")
        default:
            return false
        }
        return true
    }

    /// The properties panel's, while one of its fields has the keyboard.
    private static var fieldSuggester: (any DebugSuggester)? {
        guard let fieldEditor = NSApp.windows.first(where: \.isVisible)?.firstResponder as? NSTextView, fieldEditor.isFieldEditor else { return nil }
        return properties?.suggester
    }

    /// The suggester of the editor that shows the note: the visual editor's, or the source editor's.
    private static var noteSuggester: (any DebugSuggester)? {
        if let textView, textView.window != nil {
            return (textView.delegate as? VisualEditor.Coordinator)?.suggester
        }
        return (sourceTextView?.delegate as? MarkdownEditor.Coordinator)?.suggester
    }

    /// Types into the field that has the keyboard one character at a time, through its field editor, as the keyboard does.
    private static func typeInField(_ text: String) async -> Bool {
        guard let fieldEditor = NSApp.windows.first(where: \.isVisible)?.firstResponder as? NSTextView, fieldEditor.isFieldEditor else {
            print("drive=error no field has the keyboard")
            return false
        }
        for character in text {
            fieldEditor.insertText(String(character), replacementRange: NSRange(location: NSNotFound, length: 0))
            // The field's view hears of the change on its next update.
            try? await Task.sleep(for: .milliseconds(30))
        }
        return true
    }

    /// `after=`, `select=` and `type=` for the source editor, the same as the visual editor's.
    static func editSource(_ textView: NSTextView, _ command: String, _ argument: String) async -> Bool {
        switch command {
        case "type":
            for character in argument {
                textView.insertText(String(character), replacementRange: NSRange(location: NSNotFound, length: 0))
                try? await Task.sleep(for: .milliseconds(30))
            }
        default:
            let found = (textView.string as NSString).range(of: argument)
            guard found.location != NSNotFound else {
                print("drive=error not found: \(argument)")
                return false
            }
            textView.window?.makeFirstResponder(textView)
            textView.setSelectedRange(command == "after" ? NSRange(location: NSMaxRange(found), length: 0) : found)
        }
        return true
    }
}
#endif
