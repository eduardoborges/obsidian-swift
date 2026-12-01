#if DEBUG
import AppKit
import VaultKit

extension EditorDriver {
    static let pasteSteps: Set<String> = ["pastehtml", "pasteplain", "editmenu"]

    /// Steps that paste a web page's HTML into the editor, in either view, through a pasteboard of their own so the
    /// user's clipboard stays as it is. `pastehtml=PATH` puts the HTML file at PATH on that pasteboard along with its
    /// text, as a browser's Copy does, and runs Edit › Paste over the selection. `pasteplain=PATH` runs Paste and Match
    /// Style instead. A PATH that starts with `/` can be any file the app can read, such as one in its container. Any
    /// other PATH is a vault file. Both print `drive=paste` with what went into the note and Edit › Undo's name.
    /// `editmenu` prints the Edit menu's items and their shortcuts, one `drive=editmenu` line each, and runs none. A
    /// last line gives the editor the keyboard and names the view that Paste and Match Style would reach.
    static func drivePaste(_ command: String, _ argument: String) async -> Bool {
        if command == "editmenu" {
            refreshMenuBar()
            guard let menu = NSApp.mainMenu?.items.first(where: { $0.title == "Edit" })?.submenu else {
                print("drive=error no Edit menu")
                return false
            }
            for item in menu.items where !item.isSeparatorItem {
                print("drive=editmenu \(item.title.debugDescription) key=\(shortcut(of: item)) action=\(item.action.map(NSStringFromSelector) ?? "none")")
            }
            // Where Paste and Match Style's action goes once the editor has the keyboard, found without running it.
            let editor = [textView, sourceTextView].lazy.compactMap({ $0 }).first(where: { $0.window != nil })
            editor?.window?.makeFirstResponder(editor)
            var target = editor?.window?.firstResponder
            while let responder = target, !responder.responds(to: #selector(NSTextView.pasteAsPlainText(_:))) {
                target = responder.nextResponder
            }
            print("drive=editmenu pasteAsPlainText target=\(target.map { String(describing: type(of: $0)) } ?? "none")")
            return true
        }
        guard let editor = [textView, sourceTextView].lazy.compactMap({ $0 }).first(where: { $0.window != nil }), let root = vault?.root else {
            print("drive=error no editor")
            return false
        }
        let url = argument.hasPrefix("/") ? URL(filePath: argument) : root.appending(path: argument)
        guard let data = try? Data(contentsOf: url), let html = String(data: data, encoding: .utf8) else {
            print("drive=error can't read: \(argument)")
            return false
        }
        let pasteboard = NSPasteboard(name: .init("obsidian-swift-test-paste"))
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        pasteboard.setString(html, forType: .html)
        if let text = plainText(of: url, html: data) {
            pasteboard.setString(text, forType: .string)
        }

        editor.window?.makeFirstResponder(editor)
        // A copy, because the text view's string changes under a bridged one.
        let before = NSString(string: editor.string)
        if command == "pasteplain" {
            editor.pasteAsPlainText(from: pasteboard)
        } else {
            editor.paste(from: pasteboard)
        }
        // The editor restyles and moves its widgets on the next turns.
        try? await Task.sleep(for: .milliseconds(200))
        let after = editor.string as NSString
        print("drive=paste \(command) inserted=\(inserted(from: before, to: after).debugDescription) undo=\(editor.undoManager?.undoActionName ?? "")")
        return true
    }

    /// The text a browser puts on the pasteboard next to the HTML: the `.txt` file beside it when there's one, or
    /// else the HTML's text as AppKit reads it, without the placeholders it puts in for pictures.
    private static func plainText(of url: URL, html: Data) -> String? {
        if let text = try? String(contentsOf: url.deletingPathExtension().appendingPathExtension("txt"), encoding: .utf8) {
            return text
        }
        return NSAttributedString(html: html, documentAttributes: nil)?.string.replacing("\u{FFFC}", with: "")
    }

    /// The text that went in between `before` and `after`, found from the ends both share.
    private static func inserted(from before: NSString, to after: NSString) -> String {
        var start = 0
        while start < min(before.length, after.length), before.character(at: start) == after.character(at: start) {
            start += 1
        }
        var end = 0
        while end < min(before.length, after.length) - start,
              before.character(at: before.length - 1 - end) == after.character(at: after.length - 1 - end) {
            end += 1
        }
        return after.substring(with: NSRange(location: start, length: after.length - start - end))
    }

    private static func shortcut(of item: NSMenuItem) -> String {
        guard !item.keyEquivalent.isEmpty else { return "none" }
        let modifiers = item.keyEquivalentModifierMask
        var keys = ""
        if modifiers.contains(.control) { keys += "ctrl+" }
        if modifiers.contains(.option) { keys += "opt+" }
        // An uppercase key equivalent means the lowercase key with ⇧.
        if modifiers.contains(.shift) || item.keyEquivalent != item.keyEquivalent.lowercased() { keys += "shift+" }
        if modifiers.contains(.command) { keys += "cmd+" }
        return keys + item.keyEquivalent.lowercased()
    }
}
#endif
