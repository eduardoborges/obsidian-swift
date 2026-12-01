#if DEBUG
import AppKit
import VaultKit

extension EditorDriver {
    /// The table the `t…` steps work on, picked with `ttable=TEXT`. The note's first table when unset.
    nonisolated(unsafe) private static var tableText: String?

    /// Steps for the editor's tables. `tables` prints one `drive=table` line per table in the note: its size, whether
    /// its grid shows (or its text, with `source`), its frame, the cell being edited and the field's text. `ttable=TEXT`
    /// picks the table whose Markdown holds `TEXT`. `tcell=R,C` puts the field on a cell (row 0 is the header), and
    /// `tclick=R,C` clicks the middle of the cell through the window, so hit testing picks the cell. `ttype=TEXT`
    /// replaces the field's text the way typing does, and `tkey=tab`, `backtab`, `return` and `escape` press that key
    /// in the field. `taction=NAME` runs a `TableAction` (as `addRowBelow` or `alignCenter`) on the cell being edited,
    /// as Format › Table does, and `tmenu=R,C` prints a cell's context menu with each item's state. `tinsert` runs
    /// Format › Insert Table, and `tsource` prints the table's Markdown. `tsave` saves the note as File › Save does,
    /// which takes the text typed in a cell that hasn't moved on, and prints whether the note is still dirty. `tedit`
    /// runs Format › Table › Edit Cell for the cell the caret is in, in a table's Markdown (put it there with `after=`).
    /// While a cell is being edited, the `drive=table` line also gives the cell's frame (`cell=`) and the field's
    /// (`fieldframe=`), in the grid's coordinates.
    static func driveTables(_ command: String, _ argument: String) -> Bool {
        guard let textView, let host = (textView.delegate as? VisualEditor.Coordinator)?.widgets else {
            print("drive=error no editor")
            return false
        }
        let text = textView.string as NSString
        let tables = host.widgets
            .filter { $0.view.content is TableWidgetContent }
            .sorted { $0.range.location < $1.range.location }
        if command == "ttable" {
            tableText = argument.isEmpty ? nil : argument
            print("drive=ttable \(argument)")
            return true
        }
        if command == "tedit" {
            guard let caret = host.tableCaret else {
                print("drive=error the caret isn't in a table's Markdown")
                return false
            }
            host.editCellAtCaret()
            print("drive=tedit \(caret.cell.row),\(caret.cell.column)")
            return true
        }
        if command == "tsave" {
            vault?.openNote?.saveIfNeeded()
            print("drive=tsave dirty=\(vault?.openNote?.isDirty ?? false)")
            return true
        }
        if command == "tinsert" {
            let inserted = NSApp.sendAction(#selector(LiveTextView.insertTable(_:)), to: nil, from: nil)
            print("drive=tinsert \(inserted ? "sent" : "no target")")
            return inserted
        }
        if command == "tables" {
            for widget in tables {
                guard let content = widget.view.content as? TableWidgetContent else { continue }
                let state = widget.view.isHidden
                    ? (textView.textStorage?.attribute(.liveHidden, at: widget.range.location, effectiveRange: nil) == nil ? "source" : "offscreen")
                    : "shown"
                let frame = widget.view.frame
                let editing = content.editing.map { "\($0.row),\($0.column)" } ?? "none"
                let cellFrame = content.editing.flatMap(content.frame(of:)).map { " cell=\(Self.frameText($0))" } ?? ""
                let fieldFrame = content.field.isHidden ? "" : " fieldframe=\(Self.frameText(content.field.frame))"
                print("drive=table \(content.table.rowCount)x\(content.table.columnCount) \(state) \(Int(frame.minX)),\(Int(frame.minY)) \(Int(frame.width))x\(Int(frame.height)) editing=\(editing) field=\(content.field.stringValue.debugDescription)\(cellFrame)\(fieldFrame)")
            }
            print("drive=tables \(tables.count)")
            return true
        }

        guard let widget = tables.first(where: { tableText.map(text.substring(with: $0.range).contains) ?? true }),
              let content = widget.view.content as? TableWidgetContent else {
            print("drive=error no table: \(tableText ?? "")")
            return false
        }
        func cell(_ argument: String) -> MarkdownTable.Position? {
            let numbers = argument.split(separator: ",").compactMap { Int($0) }
            return numbers.count == 2 ? MarkdownTable.Position(row: numbers[0], column: numbers[1]) : nil
        }
        switch command {
        case "tsource":
            print("drive=tsource \(text.substring(with: widget.range).debugDescription)")
        case "tcell":
            guard let position = cell(argument) else {
                print("drive=error bad cell: \(argument)")
                return false
            }
            content.edit(position)
            print("drive=tcell \(argument) \(content.field.stringValue.debugDescription)")
        case "tclick":
            guard let position = cell(argument), let frame = content.frame(of: position), let window = content.window else {
                print("drive=error no cell on screen: \(argument)")
                return false
            }
            let point = content.convert(NSPoint(x: frame.midX, y: frame.midY), to: nil)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                if let event = NSEvent.mouseEvent(
                    with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
                ) {
                    window.sendEvent(event)
                }
            }
            print("drive=tclick \(argument) editing=\(content.editing.map { "\($0.row),\($0.column)" } ?? "none")")
        case "ttype":
            guard let editor = content.field.currentEditor() as? NSTextView else {
                print("drive=error no cell being edited")
                return false
            }
            editor.selectAll(nil)
            editor.insertText(argument, replacementRange: NSRange(location: NSNotFound, length: 0))
            print("drive=ttype \(content.field.stringValue.debugDescription)")
        case "tkey":
            let keys: [String: Selector] = [
                "tab": #selector(NSResponder.insertTab(_:)),
                "backtab": #selector(NSResponder.insertBacktab(_:)),
                "return": #selector(NSResponder.insertNewline(_:)),
                "escape": #selector(NSResponder.cancelOperation(_:)),
            ]
            guard let selector = keys[argument], let editor = content.field.currentEditor() as? NSTextView else {
                print("drive=error no key or no cell being edited: \(argument)")
                return false
            }
            editor.doCommand(by: selector)
            print("drive=tkey \(argument) editing=\(content.editing.map { "\($0.row),\($0.column)" } ?? "none")")
        case "taction":
            guard let action = TableAction.allCases.first(where: { "\($0)" == argument }) else {
                print("drive=error no action: \(argument)")
                return false
            }
            content.perform(action)
            print("drive=taction \(argument)")
        case "tmenu":
            guard let position = cell(argument), let frame = content.frame(of: position),
                  let menu = content.contextMenu(at: NSPoint(x: frame.midX, y: frame.midY)) else {
                print("drive=error no menu for cell: \(argument)")
                return false
            }
            for item in menu.items where !item.isSeparatorItem {
                print("drive=titem \(item.title) \(item.isEnabled ? "enabled" : "disabled")\(item.state == .on ? " checked" : "")")
            }
        default:
            return false
        }
        return true
    }

    private static func frameText(_ rect: CGRect) -> String {
        "\(Int(rect.minX)),\(Int(rect.minY)) \(Int(rect.width))x\(Int(rect.height))"
    }
}
#endif
