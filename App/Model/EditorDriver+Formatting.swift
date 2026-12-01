#if DEBUG
import AppKit
import VaultKit

extension EditorDriver {
    static let formattingSteps: Set<String> = ["rtoggle", "line", "format", "pasteboard", "find", "cmdkey"]

    /// The Edit › Find commands `find=NAME` runs, by name.
    private static let findActions: [String: NSTextFinder.Action] = [
        "show": .showFindInterface, "replace": .showReplaceInterface, "next": .nextMatch,
        "previous": .previousMatch, "selection": .setSearchString,
    ]

    /// The note editor's window. NSApp.keyWindow is nil while the app isn't active, as under scripts/snapshot.sh.
    private static var editorWindow: NSWindow? {
        NSApp.keyWindow ?? (MarkdownTextView.lastFocused ?? textView)?.window
    }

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
    /// command down the responder chain of the note's window, as the menu does from the key window, and prints the
    /// caret's line and the selection afterwards: `bold`, `italic`, `strikethrough`, `highlight`, `code`, `link`, `h1`
    /// to `h6`, `body`, `bullet`, `numbered`, `checklist`, `quote`, `callout`, `rule`, `deleteline`, `copy` and `cut`.
    /// `pasteboard` prints the pasteboard's text. Put the caret or selection first with `after=` or `select=`, which
    /// also give the editor the keyboard. `find=NAME` runs Edit › Find's `show`, `replace`, `next`, `previous` or
    /// `selection` in the note's window and prints whether the find bar is showing, its frame, the selection and what
    /// has the keyboard; `find=state` only prints, and `find=type:TEXT` types into whatever has the keyboard, as the
    /// find bar's field after `find=show`. `cmdkey=KEYS` presses ⌘ with a key and optional `shift+`, `opt+` or `ctrl+`
    /// on the menu bar, as the keyboard does (`cmdkey=b`, `cmdkey=shift+g`), and prints whether a menu item took it.
    /// Under scripts/snapshot.sh the app is never active and has no key window, so a Format or Find command reached
    /// through `cmdkey=` beeps. `format=` and `find=` act on the note's window instead.
    static func driveFormatting(_ command: String, _ argument: String) async -> Bool {
        if command == "format" {
            guard let (action, tag) = formatActions[argument] else {
                print("drive=error unknown format: \(argument)")
                return false
            }
            let sender = NSMenuItem()
            sender.tag = tag
            if editorWindow?.firstResponder?.tryToPerform(action, with: sender) != true {
                print("drive=error nothing took format: \(argument)")
            }
            try? await Task.sleep(for: .milliseconds(100))
            let editor = (editorWindow?.firstResponder as? MarkdownTextView) ?? textView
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
        if command == "find" {
            if argument.hasPrefix("type:") {
                let responder = editorWindow?.firstResponder as? NSTextView
                responder?.insertText(String(argument.dropFirst(5)), replacementRange: NSRange(location: NSNotFound, length: 0))
                try? await Task.sleep(for: .milliseconds(300))
            } else if argument != "state" {
                guard let action = findActions[argument] else {
                    print("drive=error unknown find: \(argument)")
                    return false
                }
                EditorFindButtons.perform(action, in: editorWindow)
                try? await Task.sleep(for: .milliseconds(300))
            }
            let editor = (editorWindow?.firstResponder as? MarkdownTextView) ?? MarkdownTextView.lastFocused
            let scrollView = editor?.enclosingScrollView
            let bar = scrollView?.findBarView.map { "\($0.frame)" } ?? "none"
            let responder = editorWindow?.firstResponder.map { "\(type(of: $0))" } ?? "none"
            print("drive=find \(argument) bar=\(scrollView?.isFindBarVisible == true ? "shown" : "hidden") frame=\(bar) selection=\(editor.map { "\($0.selectedRange())" } ?? "none") responder=\(responder)")
            return true
        }
        if command == "cmdkey" {
            // `shift+g`, `opt+f` or `b`: ⌘ plus those modifiers and the key, handed to the menu bar, which gets a ⌘ key
            // before the window does.
            var modifiers: NSEvent.ModifierFlags = [.command]
            let parts = argument.split(separator: "+").map(String.init)
            for part in parts.dropLast() {
                switch part {
                case "shift": modifiers.insert(.shift)
                case "opt": modifiers.insert(.option)
                case "ctrl": modifiers.insert(.control)
                default: break
                }
            }
            let key = parts.last ?? ""
            let characters = modifiers.contains(.shift) ? key.uppercased() : key
            guard let event = NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: editorWindow?.windowNumber ?? 0, context: nil, characters: characters,
                    charactersIgnoringModifiers: key, isARepeat: false, keyCode: 0
                  ) else {
                print("drive=error no key: \(argument)")
                return false
            }
            refreshMenuBar()
            let handled = NSApp.mainMenu?.performKeyEquivalent(with: event) == true
            try? await Task.sleep(for: .milliseconds(300))
            print("drive=cmdkey \(argument) handled=\(handled)")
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
