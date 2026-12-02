#if DEBUG
import AppKit

extension EditorDriver {
    /// Steps for the command palette. `palette=open` does what ⌘P does: it reads the menu bar for the view with the
    /// keyboard (as `after=TEXT` leaves it), shows the palette, and prints that view, how many commands it found and how
    /// many are enabled. `palette=type:TEXT` types into its field as the keyboard does. `palette=rows` prints the first
    /// 12 rows as the list shows them (`palette=rows:N` prints N), each with its shortcut, `(off)` when it can't run and
    /// `(recent)` when it ran lately, plus which row is selected. `palette=down`, `palette=up`, `palette=return` and
    /// `palette=escape` reach the field as those keys do. `palette=run:N` clicks row `N`, counted from 0. After a command
    /// runs, the step prints its title, what has the keyboard and the window's view. Commands that touch the
    /// pasteboard, open other apps or windows, or quit don't run in a test.
    static func drivePalette(_ argument: String) async -> Bool {
        guard let vault else {
            print("drive=error no vault")
            return false
        }
        let (action, value) = argument.firstIndex(of: ":").map { (String(argument[..<$0]), String(argument[argument.index(after: $0)...])) }
            ?? (argument, "")
        if action == "open" {
            vault.toggleCommandPalette()
            try? await Task.sleep(for: .milliseconds(400))
            guard let palette = vault.commandPalette else {
                print("drive=error no palette")
                return false
            }
            let target = palette.target.map { String(describing: type(of: $0)) } ?? "none"
            print("drive=palette open target=\(target) commands=\(palette.commands.count) enabled=\(palette.commands.count(where: \.isEnabled)) focus=\(keyboardOwner())")
            return true
        }
        guard let palette = vault.commandPalette else {
            print("drive=error no palette")
            return false
        }
        switch action {
        case "type":
            guard let fieldEditor = paletteFieldEditor() else { return false }
            for character in value {
                fieldEditor.insertText(String(character), replacementRange: NSRange(location: NSNotFound, length: 0))
                try? await Task.sleep(for: .milliseconds(30))
            }
            printRows(of: palette, limit: 12)
        case "rows":
            printRows(of: palette, limit: Int(value) ?? 12)
        case "down", "up", "return", "escape":
            guard let fieldEditor = paletteFieldEditor() else { return false }
            let selector = switch action {
            case "down": #selector(NSResponder.moveDown(_:))
            case "up": #selector(NSResponder.moveUp(_:))
            case "return": #selector(NSResponder.insertNewline(_:))
            default: #selector(NSResponder.cancelOperation(_:))
            }
            if action == "return", let selection = palette.selection, !runsInTests(palette, selection) {
                return false
            }
            let title = palette.selection.map { palette.commands[palette.matches[$0].index].title } ?? "none"
            CommandPalette.lastOutcome = "none"
            fieldEditor.doCommand(by: selector)
            try? await Task.sleep(for: .milliseconds(action == "return" ? 800 : 200))
            if vault.commandPalette == nil {
                printAfterRun(action == "return" ? title : "escape")
            } else {
                printRows(of: palette, limit: 12)
            }
        case "run":
            guard let index = Int(value), palette.matches.indices.contains(index) else {
                print("drive=error no row: \(value)")
                return false
            }
            guard runsInTests(palette, index) else { return false }
            let title = palette.commands[palette.matches[index].index].title
            CommandPalette.lastOutcome = "none"
            palette.run(matchAt: index)
            try? await Task.sleep(for: .milliseconds(800))
            printAfterRun(title)
        default:
            print("drive=error unknown palette step: \(argument)")
            return false
        }
        return true
    }

    private static func paletteFieldEditor() -> NSTextView? {
        let window = NSApp.windows.first(where: \.isVisible)
        guard let fieldEditor = window?.firstResponder as? NSTextView, fieldEditor.isFieldEditor,
              (fieldEditor.delegate as? NSView)?.identifier == CommandPalette.fieldIdentifier else {
            print("drive=error the palette's field doesn't have the keyboard (\(keyboardOwner()))")
            return nil
        }
        return fieldEditor
    }

    /// Commands a test run must leave alone because they use the general pasteboard, open other apps, panels or
    /// windows, fill in personal data or delete files.
    private static func runsInTests(_ palette: CommandPalette, _ index: Int) -> Bool {
        let command = palette.commands[palette.matches[index].index]
        let title = command.path.last ?? ""
        let refused = command.path.contains { $0.hasPrefix("Copy") || $0.hasPrefix("Paste") || $0 == "Cut" }
            || title.hasSuffix("…") && title.hasPrefix("Export")
            || command.title.contains("obsidian://") || command.path.first == "Help" || command.path.contains("AutoFill")
            || ["Show in Finder", "Open in Default App", "Open Vault…", "Delete", "Start Dictation…", "Emoji & Symbols", "Settings…"].contains(title)
        if refused {
            print("drive=error not run in a test: \(command.title)")
        }
        return !refused
    }

    private static func printRows(of palette: CommandPalette, limit: Int) {
        let recent = Set(CommandPalette.recentTitles)
        let rows = palette.matches.prefix(limit).enumerated().map { position, match in
            let command = palette.commands[match.index]
            return "\(position). \(command.title)" + (command.shortcut.isEmpty ? "" : " \(command.shortcut)")
                + (command.isEnabled ? "" : " (off)") + (recent.contains(command.title) ? " (recent)" : "")
        }
        print("drive=palette query=\(palette.query.debugDescription) matches=\(palette.matches.count) selected=\(palette.selection.map(String.init) ?? "none")")
        for row in rows {
            print("drive=palette row \(row)")
        }
    }

    private static func printAfterRun(_ title: String) {
        let mode = vault.map { "\($0.mode)" + ($0.showsMarkdownSource ? " source" : "") } ?? "none"
        let what = title == "escape" ? "closed" : "ran=\(title.debugDescription) outcome=\(CommandPalette.lastOutcome.debugDescription)"
        print("drive=palette \(what) open=\(vault?.commandPalette != nil) focus=\(keyboardOwner()) mode=\(mode) inspector=\(vault?.isShowingBacklinks ?? false) quickopen=\(vault?.isShowingQuickOpen ?? false)")
    }

    /// What has the keyboard in the window, with a field standing for its field editor.
    private static func keyboardOwner() -> String {
        let responder = NSApp.windows.first(where: \.isVisible)?.firstResponder
        let owner = (responder as? NSTextView)?.isFieldEditor == true ? (responder as? NSTextView)?.delegate as AnyObject? : responder
        return owner.map { String(describing: type(of: $0)) } ?? "none"
    }
}
#endif
