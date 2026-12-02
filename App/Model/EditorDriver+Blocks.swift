#if DEBUG
import AppKit
import VaultKit

extension EditorDriver {
    static let blockSteps: Set<String> = ["block", "blockkey", "pastestring", "pastelink", "pastelinkplain"]

    /// Steps for Edit › Move Line Up, Move Line Down and Duplicate Line, and for pasting a web address over selected
    /// text. `block=up`, `block=down` and `block=duplicate` send the command to whatever has the keyboard in the note's
    /// window, as `format=` does, and print the caret's line, the selection and Edit › Undo's name. `blockkey=up` and
    /// `blockkey=down` run the menu bar item ⇧⌘↑ or ⇧⌘↓ reaches and print it, as `cmdkey=` does for keys it can name.
    /// `pastestring=TEXT` runs Edit › Paste with only TEXT on a private pasteboard, so the clipboard stays as it is.
    /// `pastelink=URL` puts URL there as a browser's Copy Link does (text, URL and HTML) and runs Edit › Paste.
    /// `pastelinkplain=URL` runs Paste and Match Style on the same pasteboard. The paste steps print `drive=paste` with
    /// what went in and Edit › Undo's name. Each step ends its event, as a key press does, so Edit › Undo takes the
    /// steps back one at a time.
    static func driveBlocks(_ command: String, _ argument: String) async -> Bool {
        switch command {
        case "block":
            let actions = [
                "up": #selector(MarkdownTextView.moveLinesUp(_:)),
                "down": #selector(MarkdownTextView.moveLinesDown(_:)),
                "duplicate": #selector(MarkdownTextView.duplicateLines(_:)),
            ]
            guard let action = actions[argument] else {
                print("drive=error unknown block: \(argument)")
                return false
            }
            let window = NSApp.keyWindow ?? (MarkdownTextView.lastFocused ?? textView)?.window
            if window?.firstResponder?.tryToPerform(action, with: nil) != true {
                print("drive=error nothing took block: \(argument)")
            }
            await endEvent()
            try? await Task.sleep(for: .milliseconds(150))
            guard let editor = (window?.firstResponder as? MarkdownTextView) ?? textView else {
                print("drive=error no editor")
                return false
            }
            let text = editor.string as NSString
            let selection = editor.selectedRange()
            let line = text.lineRange(for: NSRange(location: min(selection.location, text.length), length: 0))
            let lineText = text.substring(with: line).trimmingCharacters(in: .newlines)
            print("drive=block \(argument) line=\(lineText.debugDescription) selection=\(selection) undo=\(editor.undoManager?.undoActionName ?? "")")
            return true
        case "blockkey":
            let keys = ["up": String(UnicodeScalar(UInt16(NSUpArrowFunctionKey))!), "down": String(UnicodeScalar(UInt16(NSDownArrowFunctionKey))!)]
            guard let key = keys[argument] else {
                print("drive=error unknown blockkey: \(argument)")
                return false
            }
            refreshMenuBar()
            let items = menuItems(withShortcut: key, [.command, .shift])
            guard let item = items.first else {
                print("drive=blockkey \(argument) handled=false item=none")
                return true
            }
            item.menu?.update()
            if item.isEnabled, let menu = item.menu {
                menu.performActionForItem(at: menu.index(of: item))
            }
            await endEvent()
            try? await Task.sleep(for: .milliseconds(300))
            let others = items.count > 1 ? " also=\(items.dropFirst().map(\.title))" : ""
            print("drive=blockkey \(argument) handled=\(item.isEnabled) item=\(item.title.debugDescription) \(item.isEnabled ? "enabled" : "disabled")\(others)")
            return true
        default:
            return await pasteOnOwnPasteboard(command, argument)
        }
    }

    private static func pasteOnOwnPasteboard(_ command: String, _ argument: String) async -> Bool {
        let window = NSApp.keyWindow ?? (MarkdownTextView.lastFocused ?? textView)?.window
        let candidates = [window?.firstResponder as? MarkdownTextView, textView, sourceTextView]
        guard let editor = candidates.lazy.compactMap({ $0 }).first(where: { $0.window != nil }) else {
            print("drive=error no editor")
            return false
        }
        let pasteboard = NSPasteboard(name: .init("obsidian-swift-test-paste"))
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        if command == "pastestring" {
            pasteboard.setString(argument, forType: .string)
        } else {
            pasteboard.setString(argument, forType: .string)
            pasteboard.setString(argument, forType: .URL)
            pasteboard.setString("<meta charset='utf-8'><a href=\"\(argument)\">\(argument)</a>", forType: .html)
        }

        // A copy, because the text view's string changes under a bridged one.
        let before = NSString(string: editor.string)
        if command == "pastelinkplain" {
            editor.pasteAsPlainText(from: pasteboard)
        } else {
            editor.paste(from: pasteboard)
        }
        await endEvent()
        try? await Task.sleep(for: .milliseconds(200))
        let after = editor.string as NSString
        print("drive=paste \(command) inserted=\(inserted(from: before, to: after).debugDescription) undo=\(editor.undoManager?.undoActionName ?? "")")
        return true
    }
}
#endif
