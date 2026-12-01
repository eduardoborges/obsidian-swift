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
    /// would reach, without sending it. `wmenu=NAME@X,Y` prints the menu a right-click at X,Y opens, measured from the top
    /// left of the first widget whose text holds NAME. `wmenu=NAME@X,Y>TITLE` also chooses the item TITLE, even in a
    /// submenu. `axwidgets` prints the widgets VoiceOver can reach, with their roles and labels, each followed by the
    /// elements inside it, indented.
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
                } else if textView.textStorage?.attribute(.liveHidden, at: widget.range.location, effectiveRange: nil) == nil {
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
        case "wmenu":
            let parts = argument.split(separator: "@", maxSplits: 1).map(String.init)
            let place = parts.count == 2 ? parts[1].split(separator: ">", maxSplits: 1).map(String.init) : []
            let numbers = place.first?.split(separator: ",").compactMap { Double($0) } ?? []
            guard numbers.count == 2, let widget = widgets.first(where: { text.substring(with: $0.range).contains(parts[0]) }),
                  let window = widget.view.window else {
                print("drive=error no widget menu: \(argument)")
                return false
            }
            let view = widget.view
            let local = NSPoint(x: numbers[0], y: view.isFlipped ? numbers[1] : view.bounds.height - numbers[1])
            guard let event = NSEvent.mouseEvent(
                with: .rightMouseDown, location: view.convert(local, to: nil), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                eventNumber: 0, clickCount: 1, pressure: 1
            ), let menu = view.menu(for: event) else {
                print("drive=wmenu none")
                return true
            }
            menu.update()
            printMenu(menu, depth: 0)
            if place.count == 2 {
                guard let (parent, index) = item(titled: place[1], in: menu) else {
                    print("drive=error no menu item: \(place[1])")
                    return false
                }
                parent.performActionForItem(at: index)
                print("drive=wmenu chose \(place[1])")
            }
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

    private static func printMenu(_ menu: NSMenu, depth: Int) {
        for item in menu.items where !item.isSeparatorItem {
            print("drive=wmenu \(String(repeating: "  ", count: depth))\(item.title)\(item.isEnabled ? "" : " disabled")\(item.state == .on ? " checked" : "")")
            if let submenu = item.submenu {
                submenu.update()
                printMenu(submenu, depth: depth + 1)
            }
        }
    }

    private static func item(titled title: String, in menu: NSMenu) -> (NSMenu, Int)? {
        for (index, item) in menu.items.enumerated() {
            if item.title == title { return (menu, index) }
            if let submenu = item.submenu, let found = self.item(titled: title, in: submenu) { return found }
        }
        return nil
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
