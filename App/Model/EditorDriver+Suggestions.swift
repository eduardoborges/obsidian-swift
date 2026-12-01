#if DEBUG
import AppKit

extension EditorDriver {
    /// Steps for the link and tag suggestions. Type `[[` or `#` with `type=` to open them. `suggest` waits for the
    /// rows to catch up with the text, then prints the list: the context, whether the panel shows, the selected
    /// row, each row's title, detail and badge, the hint keys, the panel's frame on screen and what VoiceOver was
    /// last told, which comes 600 ms after typing pauses. `suggestpick=N`
    /// clicks row `N`, counted from 0. `suggesthover=N` acts as if the pointer came over row `N` without moving, as
    /// when rows slide under it, and `suggesthover=N,moved` as if the mouse had just moved there. `key=down`,
    /// `key=up`, `key=return`, `key=tab` and `key=escape` reach the list through the editor, as the keyboard does.
    static func driveSuggestions(_ command: String, _ argument: String) async -> Bool {
        guard let suggester = (textView?.delegate as? VisualEditor.Coordinator)?.suggester else {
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
}
#endif
