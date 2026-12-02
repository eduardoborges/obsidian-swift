#if DEBUG
import AppKit
import VaultKit

extension EditorDriver {
    /// Steps for the editor's widgets. `widgets` prints one `drive=widget` line per embed in the note, in order:
    /// its text, whether it's a block, below its line's text (`belowLine`) or inline, whether it shows (or its text
    /// does, with `source`, or it's out of sight, with `offscreen`), its frame in the text view and its kind of view. `pick=NAME` clicks the widget of the
    /// first embed whose text holds `NAME`, which selects it, and `pickopen=NAME` double-clicks it, which opens its
    /// file. With a widget selected, `key=return`, `key=left`, `key=escape` and `key=delete` reach it, and
    /// `wtype=TEXT` types into it the way the keyboard does. `target=cut:` prints which view a menu action like Cut
    /// would reach, without sending it, and `axwidgets` prints the widgets VoiceOver can reach, with their roles and
    /// labels, each followed by the elements inside it, indented.
    static func driveWidgets(_ command: String, _ argument: String) -> Bool {
        guard let textView, let host = (textView.delegate as? VisualEditor.Coordinator)?.widgets else {
            print("drive=error no editor")
            return false
        }
        let text = textView.string as NSString
        let widgets = host.widgets.sorted { $0.range.location < $1.range.location }
        switch command {
        case "widgets":
            for widget in widgets {
                let frame = widget.view.frame
                let state = if !widget.view.isHidden {
                    "shown"
                } else if textView.textStorage?.attribute(.liveHidden, at: widget.anchorLocation, effectiveRange: nil) == nil {
                    "source"
                } else {
                    "offscreen"
                }
                print("drive=widget \(text.substring(with: widget.range)) \(widget.placement) \(state) \(Int(frame.minX)),\(Int(frame.minY)) \(Int(frame.width))x\(Int(frame.height)) \(type(of: widget.view.content))")
            }
            let selected = widgets.first { textView.window?.firstResponder === $0.view }
            print("drive=widgets \(widgets.count), selected \(selected.map { text.substring(with: $0.range) } ?? "none")")
        case "pick", "pickopen":
            guard let widget = widgets.first(where: { text.substring(with: $0.range).contains(argument) }) else {
                print("drive=error no widget: \(argument)")
                return false
            }
            textView.window?.makeFirstResponder(widget.view)
            if command == "pickopen" {
                host.open(widget.id)
            }
            print("drive=picked \(text.substring(with: widget.range))")
        case "target":
            let target = NSApp.target(forAction: NSSelectorFromString(argument), to: nil, from: nil)
            print("drive=target \(argument) \(target.map { String(describing: type(of: $0)) } ?? "none")")
        case "axwidgets":
            let children = textView.accessibilityChildren() ?? []
            let widgets = children.compactMap { $0 as? EditorWidgetView }
            for widget in widgets {
                print("drive=ax \(widget.accessibilityRole()?.rawValue ?? "none") \(widget.accessibilityLabel() ?? "")")
                printAccessibilityChildren(of: widget, depth: 1)
            }
            print("drive=ax \(widgets.count) of \(children.count) children")
        case "wtype":
            guard let widget = textView.window?.firstResponder as? EditorWidgetView else {
                print("drive=error no widget selected")
                return false
            }
            widget.insertText(argument)
            print("drive=typed \(argument)")
        default:
            return false
        }
        return true
    }

    private static func printAccessibilityChildren(of element: Any, depth: Int) {
        guard depth <= 4 else { return }
        for child in accessibility("accessibilityChildren", of: element) as? [Any] ?? [] {
            let role = accessibility("accessibilityRole", of: child) as? String ?? "none"
            let label = accessibility("accessibilityLabel", of: child) as? String ?? ""
            let value = (accessibility("accessibilityValue", of: child) as? String).map {
                " = " + $0.prefix(40).replacingOccurrences(of: "\n", with: "\\n")
            } ?? ""
            print("drive=ax \(String(repeating: "  ", count: depth))\(role) \(label)\(value)")
            printAccessibilityChildren(of: child, depth: depth + 1)
        }
    }

    /// SwiftUI's accessibility elements don't cast to `NSAccessibilityProtocol`, so this calls their getters by name.
    private static func accessibility(_ getter: String, of element: Any) -> Any? {
        guard let object = element as? NSObject, object.responds(to: NSSelectorFromString(getter)) else { return nil }
        return object.value(forKey: getter)
    }
}
#endif
