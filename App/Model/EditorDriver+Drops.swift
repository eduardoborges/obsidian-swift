#if DEBUG
import AppKit
import VaultKit

extension EditorDriver {
    static let dropSteps: Set<String> = [
        "dropat", "holdshift", "droptext", "dropmd", "dropurl", "drophtml", "droprtf", "dropcard", "dragto", "dragcopyto",
    ]

    /// Where the next drop goes, set by `dropat`.
    private static var dropTarget: String?
    /// Whether the next drop goes in as with Shift held, set by `holdshift`.
    private static var holdsShift = false

    /// Steps that drag text over the editor, in either view, and drop it through the text view's own drag methods and
    /// a pasteboard of their own, so the user's clipboard stays as it is.
    ///
    /// `droptext=TEXT` drops plain text from another app, and `dropcard=TEXT` drops it from another view of this app, as
    /// a kanban card's drag does. `dropmd=TEXT` drops Markdown with its text. `dropurl=URL` drops a link whose text is
    /// its address, as a browser drags one, and `dropurl=URL>TEXT` one with other text. `drophtml=PATH` drops an HTML
    /// file with its text, like a selection dragged from a web page, and `droprtf=PATH` an RTF file with its text, like
    /// one from TextEdit. A PATH that starts with `/` can be any file the app can read, and any other PATH is a vault
    /// file. `\n` in TEXT is a line break.
    ///
    /// These drop at the caret. `dropat=TEXT` moves the next drop to the start of the first `TEXT`, even inside hidden
    /// syntax, `dropat=@NAME` to the middle of the first embed whose Markdown holds NAME, and `dropat=^` to the top edge
    /// of the text view, above the properties and the first line. `holdshift` drops the next one as with Shift held,
    /// which skips the step that reads the modifier keys.
    ///
    /// `dragto=TEXT` drags the selection the way the text view's own drag does and drops it at the start of the first
    /// `TEXT`, and `dragcopyto=TEXT` does the same with Option held. Only the drop runs: the end of the drag, where the
    /// text view could also delete the text as the drag's source, needs a drag started by the pointer.
    ///
    /// Each prints `drive=drop` with the operation the editor offered, what went in, the selection afterwards and
    /// Undo's name, then the line the selection ends on.
    static func driveDrops(_ command: String, _ argument: String) async -> Bool {
        switch command {
        case "dropat":
            dropTarget = argument.isEmpty ? nil : unescaped(argument)
            return true
        case "holdshift":
            holdsShift = true
            return true
        default:
            break
        }
        guard let editor = [textView, sourceTextView].lazy.compactMap({ $0 }).first(where: { $0.window != nil }),
              let window = editor.window, let root = vault?.root else {
            print("drive=error no editor")
            return false
        }
        let pasteboard = NSPasteboard(name: .init("obsidian-swift-test-drop"))
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()

        let isSelfDrag = command == "dragto" || command == "dragcopyto"
        let target = isSelfDrag ? unescaped(argument) : dropTarget
        dropTarget = nil
        let index: Int
        var widgetFrame: NSRect?
        if target == "^" {
            index = 0
        } else if let target, target.hasPrefix("@") {
            let text = editor.string as NSString
            guard let widget = ((editor.delegate as? VisualEditor.Coordinator)?.widgets.widgets ?? [])
                .sorted(by: { $0.range.location < $1.range.location })
                .first(where: { text.substring(with: $0.range).contains(target.dropFirst()) }) else {
                print("drive=error no widget: \(target.dropFirst())")
                return false
            }
            index = widget.range.location
            widgetFrame = widget.view.frame
        } else if let target {
            let found = (editor.string as NSString).range(of: target)
            guard found.location != NSNotFound else {
                print("drive=error not found: \(target)")
                return false
            }
            index = found.location
        } else {
            index = editor.selectedRange().location
        }

        switch command {
        case "droptext", "dropcard":
            pasteboard.setString(unescaped(argument), forType: .string)
        case "dropmd":
            pasteboard.setString(unescaped(argument), forType: .init("net.daringfireball.markdown"))
            pasteboard.setString(unescaped(argument), forType: .string)
        case "dropurl":
            let parts = argument.split(separator: ">", maxSplits: 1).map(String.init)
            pasteboard.setString(parts[0], forType: .URL)
            pasteboard.setString(parts.count > 1 ? unescaped(parts[1]) : parts[0], forType: .string)
            if parts.count > 1 {
                pasteboard.setString(unescaped(parts[1]), forType: .init("public.url-name"))
            }
        case "drophtml", "droprtf":
            let url = argument.hasPrefix("/") ? URL(filePath: argument) : root.appending(path: argument)
            guard let data = try? Data(contentsOf: url) else {
                print("drive=error can't read: \(argument)")
                return false
            }
            if command == "drophtml" {
                pasteboard.setData(data, forType: .html)
                if let text = NSAttributedString(html: data, documentAttributes: nil)?.string {
                    pasteboard.setString(text.trimmingCharacters(in: .newlines), forType: .string)
                }
            } else {
                pasteboard.setData(data, forType: .rtf)
                if let text = NSAttributedString(rtf: data, documentAttributes: nil)?.string {
                    pasteboard.setString(text.trimmingCharacters(in: .newlines), forType: .string)
                }
            }
        case "dragto", "dragcopyto":
            guard editor.selectedRange().length > 0 else {
                print("drive=error nothing selected")
                return false
            }
            // What the text view's own drag puts on its pasteboard.
            editor.writeSelection(to: pasteboard, types: editor.writablePasteboardTypes)
        default:
            return false
        }

        // A drag's pointer is over the visible text, and the text view finds places only there.
        editor.scrollRangeToVisible(NSRange(location: index, length: 0))
        let point: NSPoint
        if let widgetFrame {
            point = editor.convert(NSPoint(x: widgetFrame.midX, y: widgetFrame.midY), to: nil)
        } else if target == "^" {
            point = editor.convert(NSPoint(x: editor.textContainerOrigin.x + 1, y: 2), to: nil)
        } else {
            let caret = editor.firstRect(forCharacterRange: NSRange(location: index, length: 0), actualRange: nil)
            point = window.convertPoint(fromScreen: NSPoint(x: caret.minX, y: caret.midY))
        }
        let raw = editor.characterIndexForInsertion(at: editor.convert(point, from: nil))
        // The text view's own drag allows Copy and Generic, and Option narrows that to Copy.
        let drag = if isSelfDrag {
            StandInDrag(pasteboard: pasteboard, location: point, window: window, source: editor, mask: command == "dragto" ? [.copy, .generic] : .copy)
        } else if command == "dropcard" {
            StandInDrag(pasteboard: pasteboard, location: point, window: window, source: NSView(), mask: [.copy, .move, .generic])
        } else {
            StandInDrag(pasteboard: pasteboard, location: point, window: window)
        }
        // A copy, because the text view's string changes under a bridged one.
        let before = NSString(string: editor.string)
        let operation = editor.draggingEntered(drag)
        let asPlainText = holdsShift
        holdsShift = false
        let dropped: Bool
        if operation.isEmpty {
            editor.draggingExited(drag)
            dropped = false
        } else {
            dropped = asPlainText ? editor.dropText(drag, asPlainText: true) : editor.performDragOperation(drag)
            editor.concludeDragOperation(drag)
        }

        let after = editor.string as NSString
        let selection = editor.selectedRange()
        print("drive=drop \(command) raw=\(raw) operation=\(name(of: operation)) dropped=\(dropped)"
            + " inserted=\(changed(from: before, to: after).debugDescription)"
            + " selected=\(after.substring(with: selection).debugDescription) undo=\(editor.undoManager?.undoActionName ?? "")")
        let line = after.lineRange(for: NSRange(location: min(NSMaxRange(selection), after.length), length: 0))
        print("drive=drop line=\(after.substring(with: line).debugDescription)")
        return true
    }

    private static func unescaped(_ text: String) -> String {
        text.replacingOccurrences(of: "\\n", with: "\n")
    }

    private static func name(of operation: NSDragOperation) -> String {
        switch operation {
        case []: "none"
        case .copy: "copy"
        case .generic: "move"
        case .link: "link"
        default: "\(operation.rawValue)"
        }
    }

    /// The text that changed between `before` and `after`, found from the ends both share. A move shows the span it
    /// crossed, which keeps its length.
    private static func changed(from before: NSString, to after: NSString) -> String {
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
}
#endif
