#if DEBUG
import AppKit
import VaultKit

/// Steps for the table of the open base (or the embed `bembed=` picked), which go through the same `BaseDocument`
/// methods as the table's menus.
///
/// - `sumadd=KEY/NAME/FORMULA` runs Add Summary on column `KEY`, prints its preview and saves it. The formula
///   can hold `/` but not `|`.
/// - `bwidth=KEY:WIDTH` gives a column a width, as dragging its header's edge does, and `bwidth=KEY:` gives it its own
///   width back. It prints the view's widths.
/// - `bdrop=KEY>TARGET` drops the header of `KEY` on the left half of the header of `TARGET`, and `bdrop=KEY>>TARGET`
///   on its right half. It prints the columns.
/// - `bsel=GROUP:ROW:COLUMN` makes that cell the active one and gives the table the keyboard, as a click on a cell
///   that isn't edited does. `bsel=-` selects nothing.
/// - `bkey=KEY,KEY` presses keys in the window, each a name like `down`, `shift-right`, `cmd-down`, `tab`,
///   `shift-tab`, `ctrl-space`, `return`, `escape` or `cmd-a`, and prints the selection, what has the keyboard and
///   what VoiceOver hears after each one.
/// - `bcopy` runs Edit › Copy on the table and prints the clipboard's plain text, with tabs as `\t`, and its types.
/// - `bpaste=TEXT` puts `TEXT` on the clipboard, with `\t` and `\n` for tabs and line breaks, runs Edit › Paste
///   and prints the selection. `bpaste` alone pastes what the clipboard holds, as after `bcopy`. `bclear` runs
///   Edit › Delete. Print the cells with `value=`.
/// - `bsuggest=NOTE/KEY/TEXT` edits that cell with `TEXT` typed and prints its suggestions, each as what the cell
///   holds once it's picked. It leaves the cell without saving.
/// - `bdate=NOTE/KEY/DATE,DATE/return|escape` edits that date cell, picks each date in turn as its date picker
///   does, then saves with Return or lets go with Escape. It prints the cell's value and the Undo action.
/// - `bclick=X,Y,COUNT` sends COUNT clicks to that point of the window, measured from its top left, through the app's
///   event queue as real clicks arrive. It prints the selection, the cell being edited and its text. Under
///   scripts/snapshot.sh the window is never key, and a lone click there doesn't reach the table.
extension EditorDriver {
    static let baseTableSteps: Set = ["sumadd", "bwidth", "bdrop", "bsel", "bkey", "bcopy", "bpaste", "bclear", "bsuggest", "bdate", "bclick"]

    static func driveBaseTable(_ command: String, _ argument: String) async -> Bool {
        guard let document = baseTarget ?? vault?.openBase else {
            print("drive=error no base")
            return false
        }
        for _ in 0..<50 where document.table == nil {
            try? await Task.sleep(for: .milliseconds(100))
        }
        switch command {
        case "sumadd":
            let parts = argument.split(separator: "/", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 3 else { return unknownTableStep(command, argument) }
            document.openSummaryEditor(for: parts[0])
            document.summaryDrafts[parts[0]] = BaseDocument.SummaryDraft(name: parts[1], formula: parts[2])
            if let draft = document.summaryDrafts[parts[0]], let preview = document.summaryPreview(of: draft, column: parts[0]) {
                print("drive=sumadd problem=\(preview.problem ?? "none") value=\(preview.values.map(\.text))")
            }
            document.saveSummary()
            let summaries = document.table?.summaries.compactMap { $0.map { "\($0.name)=\($0.value.text)" } } ?? []
            print("drive=sumadd editor=\(document.summaryEditor ?? "closed") summaries=\(summaries)")
        case "bwidth":
            let parts = argument.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 2 else { return unknownTableStep(command, argument) }
            document.setColumnWidth(Int(parts[1]), forColumn: parts[0])
            let widths = document.table?.columns.map { "\($0.key)=\(document.columnWidth(of: $0.key).map(String.init) ?? "auto")" } ?? []
            print("drive=bwidth \(widths)")
        case "bdrop":
            let keys = argument.split(separator: ">").map(String.init)
            guard keys.count == 2 else { return unknownTableStep(command, argument) }
            let moved = document.moveColumn(keys[0], beside: keys[1], after: argument.contains(">>"))
            print("drive=bdrop moved=\(moved) columns=\(document.table?.columns.map(\.key) ?? [])")
        case "bsel":
            let numbers = argument.split(separator: ":").compactMap { Int($0) }
            if numbers.count == 3 {
                document.select(BaseDocument.Position(group: numbers[0], row: numbers[1], column: numbers[2]))
                document.tableFocusRequest += 1
            } else {
                document.selection = nil
            }
            try? await Task.sleep(for: .milliseconds(300))
            print("drive=bsel \(selectionSummary(of: document))")
        case "bclick":
            let numbers = argument.split(separator: ",").compactMap { Double($0) }
            guard numbers.count >= 2, let window else { return unknownTableStep(command, argument) }
            let height = window.contentView?.frame.height ?? 0
            let location = NSPoint(x: numbers[0], y: height - numbers[1])
            for clickCount in 1...max(numbers.count > 2 ? Int(numbers[2]) : 1, 1) {
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    if let event = NSEvent.mouseEvent(
                        with: type, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                        windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clickCount, pressure: 1
                    ) {
                        NSApp.postEvent(event, atStart: false)
                    }
                }
            }
            try? await Task.sleep(for: .milliseconds(400))
            print("drive=bclick \(selectionSummary(of: document)) draft=\(document.draft.debugDescription)")
        case "bkey":
            for name in argument.split(separator: ",").map(String.init) {
                guard sendTableKey(name) else { return unknownTableStep(command, name) }
                try? await Task.sleep(for: .milliseconds(300))
                print("drive=bkey \(name) \(selectionSummary(of: document))")
            }
        case "bcopy":
            NSPasteboard.general.clearContents()
            let sent = sendToFirstResponder(#selector(NSText.copy(_:)))
            let text = NSPasteboard.general.string(forType: .string) ?? "none"
            let types = NSPasteboard.general.types?.map(\.rawValue) ?? []
            print("drive=bcopy sent=\(sent) text=\(text.replacingOccurrences(of: "\t", with: "\\t").replacingOccurrences(of: "\n", with: "\\n")) types=\(types)")
        case "bpaste", "bclear":
            if command == "bpaste", !argument.isEmpty {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(
                    argument.replacingOccurrences(of: "\\t", with: "\t").replacingOccurrences(of: "\\n", with: "\n"), forType: .string
                )
            }
            let action = command == "bpaste" ? #selector(NSText.paste(_:)) : #selector(NSText.delete(_:))
            let sent = sendToFirstResponder(action)
            try? await Task.sleep(for: .milliseconds(300))
            print("drive=\(command) sent=\(sent) \(selectionSummary(of: document))")
        case "bsuggest":
            let parts = argument.split(separator: "/", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 3, let row = document.table?.rows.first(where: { $0.item.name == parts[0] }) else {
                return unknownTableStep(command, argument)
            }
            let cell = BaseDocument.Cell(path: row.item.path, key: parts[1])
            document.beginEditing(cell)
            document.draft = parts[2]
            await document.loadSuggestions()
            print("drive=bsuggest editing=\(document.editing == cell) \(document.suggestions(for: cell).map(\.completedDraft))")
            document.cancelEdit()
        case "bdate":
            let parts = argument.split(separator: "/").map(String.init)
            guard parts.count == 4, let row = document.table?.rows.first(where: { $0.item.name == parts[0] }) else {
                return unknownTableStep(command, argument)
            }
            let cell = BaseDocument.Cell(path: row.item.path, key: parts[1])
            document.beginEditing(cell)
            for date in parts[2].split(separator: ",").compactMap({ PropertyType.dateTime.date(fromEditingText: String($0)) }) {
                document.pickDate(date)
            }
            if parts[3] == "escape" { document.cancelEdit() } else { document.commitEdit() }
            let undo = document.undoManager.map { $0.canUndo ? $0.undoActionName : "none" } ?? "none"
            let column = document.table?.columns.firstIndex { $0.key == cell.key }
            let value = column.flatMap { index in document.table?.rows.first { $0.item.path == cell.path }?.cells[index] }
            print("drive=bdate editing=\(document.editing == cell) value=\(value?.editingText ?? "nil") undo=\(undo)")
        default:
            return false
        }
        if let error = document.editError { print("drive=edit-error \(error)") }
        return true
    }

    /// The active cell, the block selected, the cell being edited and the view that has the keyboard.
    private static func selectionSummary(of document: BaseDocument) -> String {
        let keyboard = window?.firstResponder.map { String(describing: type(of: $0)) } ?? "none"
        guard let selection = document.selection else { return "selection=none editing=\(document.editing?.key ?? "none") keyboard=\(keyboard)" }
        let active = selection.active
        let cell = document.activeCell.map { "\($0.path)#\($0.key)" } ?? "?"
        return "active=\(active.group):\(active.row):\(active.column) cell=\(cell) rows=\(selection.rows) columns=\(selection.columns)"
            + " editing=\(document.editing.map { "\($0.path)#\($0.key)" } ?? "none") keyboard=\(keyboard)"
            + " say=\(document.selectionAnnouncement ?? "none")"
    }

    /// The app's window. snapshot.sh opens the app in the background, where no window is key.
    private static var window: NSWindow? {
        NSApp.keyWindow ?? NSApp.windows.first(where: \.isVisible)
    }

    /// Runs `action` from the window's first responder up the responder chain, as a menu item does. A nil-target
    /// `sendAction` starts from the key window, so it finds nothing while the app is in the background.
    private static func sendToFirstResponder(_ action: Selector) -> Bool {
        window?.firstResponder?.tryToPerform(action, with: nil) ?? false
    }

    /// Runs the menu bar item `event` is the key equivalent of. In the background no item validates, so its
    /// action goes to the first responder instead.
    private static func performMenuKey(_ event: NSEvent) -> Bool {
        guard NSApp.keyWindow == nil else { return NSApp.mainMenu?.performKeyEquivalent(with: event) == true }
        return menuAction(for: event).map(sendToFirstResponder) ?? false
    }

    /// The action of the menu bar item `event` is the key equivalent of.
    private static func menuAction(for event: NSEvent) -> Selector? {
        func find(in menu: NSMenu) -> Selector? {
            menu.items.lazy.compactMap { item in
                if let submenu = item.submenu { return find(in: submenu) }
                let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                return item.keyEquivalent == event.charactersIgnoringModifiers && item.keyEquivalentModifierMask == modifiers ? item.action : nil
            }.first
        }
        return NSApp.mainMenu.flatMap(find)
    }

    /// Presses a key in the window, with its modifiers, as the keyboard would.
    private static func sendTableKey(_ name: String) -> Bool {
        var parts = name.split(separator: "-").map(String.init)
        let keyName = parts.removeLast()
        var flags: NSEvent.ModifierFlags = []
        for modifier in parts {
            switch modifier {
            case "shift": flags.insert(.shift)
            case "cmd": flags.insert(.command)
            case "ctrl": flags.insert(.control)
            case "opt": flags.insert(.option)
            default: return false
            }
        }
        let function = { (key: Int) in String(UnicodeScalar(UInt16(key))!) }
        let keys: [String: (code: UInt16, characters: String)] = [
            "up": (126, function(NSUpArrowFunctionKey)),
            "down": (125, function(NSDownArrowFunctionKey)),
            "left": (123, function(NSLeftArrowFunctionKey)),
            "right": (124, function(NSRightArrowFunctionKey)),
            "pageup": (116, function(NSPageUpFunctionKey)),
            "pagedown": (121, function(NSPageDownFunctionKey)),
            "home": (115, function(NSHomeFunctionKey)),
            "end": (119, function(NSEndFunctionKey)),
            "tab": (48, flags.contains(.shift) ? "\u{19}" : "\t"),
            "return": (36, "\r"),
            "escape": (53, "\u{1b}"),
            "space": (49, " "),
            "delete": (51, "\u{7f}"),
            "a": (0, "a"),
            "c": (8, "c"),
            "v": (9, "v"),
        ]
        guard let key = keys[keyName], let window else { return false }
        if [123, 124, 125, 126, 115, 116, 119, 121].contains(key.code) { flags.formUnion([.function, .numericPad]) }
        let down = keyEvent(.keyDown, key, flags, in: window)
        // Command keys go to the menus first, as they do from the keyboard.
        if !(flags.contains(.command) && performMenuKey(down)) {
            window.sendEvent(down)
        }
        window.sendEvent(keyEvent(.keyUp, key, flags, in: window))
        return true
    }

    private static func keyEvent(
        _ type: NSEvent.EventType, _ key: (code: UInt16, characters: String), _ flags: NSEvent.ModifierFlags, in window: NSWindow
    ) -> NSEvent {
        NSEvent.keyEvent(
            with: type, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, characters: key.characters,
            charactersIgnoringModifiers: key.characters, isARepeat: false, keyCode: key.code
        )!
    }

    private static func unknownTableStep(_ command: String, _ argument: String) -> Bool {
        print("drive=error unknown step: \(command)=\(argument)")
        return false
    }
}
#endif
