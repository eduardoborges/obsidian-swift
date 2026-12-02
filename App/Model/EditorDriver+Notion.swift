#if DEBUG
import AppKit
import VaultKit

extension EditorDriver {
    static let notionSteps: Set<String> = ["returnmenu", "title", "titlefocus", "titletype", "titlekey", "inlinetitle", "hint"]

    /// Steps for the Notion-style touches. `returnmenu` prints the menu bar items ⌘↩ reaches and whether each is
    /// enabled. Under scripts/snapshot.sh no window is key, so the item's action can't reach the editor;
    /// `format=checklist` runs the same command.
    ///
    /// The inline title: `title` prints its text, what has the keyboard (`title`, `text` or another view), the
    /// title's selection and the reason a typed name can't be used. `titlefocus` gives the title the keyboard with
    /// the name selected, `titletype=TEXT` types over the title's selection, and `titlekey=return`, `escape`, `tab`
    /// or `down` presses that key in it. Each prints what `title` prints. `inlinetitle=true` or `false` changes
    /// the vault's Show inline title setting.
    ///
    /// `hint` prints the hint the visual editor shows on an empty note, or `none`.
    static func driveNotion(_ command: String, _ argument: String) async -> Bool {
        switch command {
        case "returnmenu":
            refreshMenuBar()
            let items = menuItems(withShortcut: "\r", [.command])
            items.forEach { $0.menu?.update() }
            let described = items.map { "\($0.title.debugDescription) \($0.isEnabled ? "enabled" : "disabled")" }
            print("drive=returnmenu \(described.isEmpty ? "none" : described.joined(separator: ", "))")
            return true
        case "hint":
            print("drive=hint \(textView?.emptyHint?.debugDescription ?? "none")")
            return true
        case "inlinetitle":
            guard let vault, let on = Bool(argument) else { return false }
            vault.changeSettings { $0.showInlineTitle = on }
            try? await Task.sleep(for: .milliseconds(400))
            print("drive=inlinetitle \(vault.config.app.showInlineTitle) shown=\(inlineTitleView != nil)")
            return true
        default:
            return await driveTitle(command, argument)
        }
    }

    private static func driveTitle(_ command: String, _ argument: String) async -> Bool {
        guard let view = inlineTitleView else {
            print("drive=title none")
            return command == "title"
        }
        switch command {
        case "title":
            break
        case "titlefocus":
            view.focus()
        case "titletype":
            guard let editor = view.field.currentEditor() as? NSTextView else {
                print("drive=error the title isn't being edited")
                return false
            }
            editor.insertText(argument, replacementRange: editor.selectedRange())
        case "titlekey":
            let selectors: [String: Selector] = [
                "return": #selector(NSResponder.insertNewline(_:)), "escape": #selector(NSResponder.cancelOperation(_:)),
                "tab": #selector(NSResponder.insertTab(_:)), "down": #selector(NSResponder.moveDown(_:)),
            ]
            guard let selector = selectors[argument], let editor = view.field.currentEditor() as? NSTextView else {
                print("drive=error can't press \(argument) in the title")
                return false
            }
            editor.doCommand(by: selector)
        default:
            return false
        }
        // A rename moves the file and updates links before the title shows the new name.
        try? await Task.sleep(for: .milliseconds(command == "title" ? 0 : 600))
        printTitle(view)
        return true
    }

    private static func printTitle(_ view: InlineTitleView) {
        let responder = view.window?.firstResponder
        let editor = view.field.currentEditor() as? NSTextView
        let keyboard: String
        if let editor, responder === editor {
            keyboard = "title"
        } else if let textView = responder as? NSTextView, textView === EditorDriver.textView || textView === EditorDriver.sourceTextView {
            keyboard = "text caret=\(textView.selectedRange().location)"
        } else {
            keyboard = responder.map { String(describing: type(of: $0)) } ?? "none"
        }
        let selection = editor.map { NSStringFromRange($0.selectedRange()) } ?? "none"
        let file = vault?.openNote?.item.path ?? "none"
        print("drive=title \(view.field.stringValue.debugDescription) keyboard=\(keyboard) selection=\(selection) problem=\(view.problem?.debugDescription ?? "none") file=\(file) frame=\(NSStringFromRect(view.frame))")
    }

    /// The inline title on screen, in whichever view of the note shows it.
    private static var inlineTitleView: InlineTitleView? {
        func find(in view: NSView) -> InlineTitleView? {
            if let title = view as? InlineTitleView { return title }
            for subview in view.subviews {
                if let title = find(in: subview) { return title }
            }
            return nil
        }
        for window in NSApp.windows where window.isVisible {
            if let contentView = window.contentView, let title = find(in: contentView) {
                return title
            }
        }
        return nil
    }
}
#endif
