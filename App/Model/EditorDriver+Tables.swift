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
    /// The `drive=table` line gives how far the grid is scrolled sideways and its whole width (`scroll=X/WIDTH`), and
    /// while a cell is being edited, the cell's frame (`cell=`) and the field's (`fieldframe=`), in the widget's
    /// coordinates as the grid is scrolled. `tclick` and `tmenu` aim at the middle of the part of the cell that shows.
    /// `twheel=DX,DY` scrolls a mouse wheel over the table, and `tswipe=DX,DY DX,DY …` swipes on a trackpad, the first
    /// pair as the swipe starts and the rest as it goes on, then a step of momentum with the last pair. Both go to the
    /// view the window finds under the middle of the table, or of the field while a cell is being edited, as a real
    /// scroll would, and print where each event went: `grid` or `note`. A negative DX shows more of the table's right
    /// side, as swiping left does, and a negative DY moves down the note. A wheel's scroll lands a turn later, so
    /// `tables` and `scroll` show it on the next step. Scroll views ignore a swipe made in code, so only its routes
    /// count. `tscrollbar` prints the view the window finds over the middle of the table's scroll bar, if it shows.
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
                let fieldFrame = content.field.isHidden ? "" : " fieldframe=\(Self.frameText(content.convert(content.field.frame, from: content.field.superview)))"
                let scroll = content.horizontalScroll
                print("drive=table \(content.table.rowCount)x\(content.table.columnCount) \(state) \(Int(frame.minX)),\(Int(frame.minY)) \(Int(frame.width))x\(Int(frame.height)) scroll=\(Int(scroll.offset))/\(Int(scroll.gridWidth)) editing=\(editing) field=\(content.field.stringValue.debugDescription)\(cellFrame)\(fieldFrame)")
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
        // A view doesn't clip to its bounds, so its visible rect can reach past them.
        let shownTable = content.visibleRect.intersection(content.bounds)
        /// The part of a cell that shows, in the widget, with the grid scrolled sideways or the note up or down.
        func shownPart(of position: MarkdownTable.Position) -> CGRect? {
            guard let frame = content.frame(of: position) else { return nil }
            let shown = frame.intersection(shownTable)
            return shown.isEmpty ? nil : shown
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
            guard let position = cell(argument), let frame = shownPart(of: position), let window = content.window else {
                print("drive=error no cell on screen: \(argument)")
                return false
            }
            let point = content.convert(NSPoint(x: frame.midX, y: frame.midY), to: nil)
            let root = window.contentView
            let hit = root?.hitTest(root?.superview?.convert(point, from: nil) ?? point)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                guard let event = NSEvent.mouseEvent(
                    with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
                ) else { continue }
                // The window is never key here, so it would take the click to become key rather than pass it on.
                // The click goes straight to the view under it, as `drag` does.
                if !window.isKeyWindow, let hit, !hit.acceptsFirstMouse(for: event) {
                    if type == .leftMouseDown {
                        hit.mouseDown(with: event)
                    } else {
                        hit.mouseUp(with: event)
                    }
                } else {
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
            guard let position = cell(argument), let frame = shownPart(of: position),
                  let menu = content.contextMenu(at: NSPoint(x: frame.midX, y: frame.midY)) else {
                print("drive=error no menu for cell: \(argument)")
                return false
            }
            for item in menu.items where !item.isSeparatorItem {
                print("drive=titem \(item.title) \(item.isEnabled ? "enabled" : "disabled")\(item.state == .on ? " checked" : "")")
            }
        case "twheel", "tswipe":
            let steps = argument.split(separator: " ").map { $0.split(separator: ",").compactMap { Int32($0) } }
            guard !steps.isEmpty, steps.allSatisfy({ $0.count == 2 }), let window = content.window, let root = window.contentView,
                  !shownTable.isEmpty else {
                print("drive=error bad scroll or no table on screen: \(argument)")
                return false
            }
            let field = content.field.isHidden ? .zero : content.convert(content.field.frame, from: content.field.superview).intersection(shownTable)
            let target = field.isEmpty ? shownTable : field
            let point = content.convert(NSPoint(x: target.midX, y: target.midY), to: nil)
            guard let hit = root.hitTest(root.superview?.convert(point, from: nil) ?? point) else {
                print("drive=error nothing under the table")
                return false
            }
            // A swipe's phases as CGEvent numbers them: began, then changed, then ended, and its momentum after.
            var events: [(deltas: [Int32], phase: Int64, momentum: Int64)] = steps.map { ($0, command == "tswipe" ? 2 : 0, 0) }
            if command == "tswipe", let last = steps.last {
                events[0].phase = 1
                events += [([0, 0], 4, 0), (last, 0, 1), ([0, 0], 0, 3)]
            }
            content.scrollRoutes = []
            for (deltas, phase, momentum) in events {
                // Made in code and handed to the view, never posted to the system.
                guard let made = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: deltas[1], wheel2: deltas[0], wheel3: 0) else { continue }
                made.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
                made.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentum)
                if let event = NSEvent(cgEvent: made) {
                    hit.scrollWheel(with: event)
                }
            }
            let routes = content.scrollRoutes.map { $0 ? "grid" : "note" }.joined(separator: ",")
            print("drive=\(command) hit=\(type(of: hit)) routes=\(routes)")
        case "tscrollbar":
            guard let scroller = content.horizontalScroller, !scroller.isHidden, let root = content.window?.contentView else {
                print("drive=tscrollbar none")
                return true
            }
            let frame = content.convert(scroller.frame, from: scroller.superview).intersection(shownTable)
            let point = content.convert(NSPoint(x: frame.midX, y: frame.midY), to: nil)
            let hit = root.hitTest(root.superview?.convert(point, from: nil) ?? point)
            print("drive=tscrollbar hit=\(hit.map { String(describing: type(of: $0)) } ?? "none") frame=\(Self.frameText(frame))")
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
