import AppKit
import VaultKit

extension VaultModel {
    /// Whether the Templates core plugin is on, which Insert Template and Insert Current Date and Time need.
    var templatesAreOn: Bool {
        config.corePlugins.isEnabled(CorePlugins.templates)
    }

    /// Whether a note is open in the editor, where text can go in at the caret.
    var canInsertInNote: Bool {
        openNote != nil && mode == .editing && !isShowingQuickOpen
    }

    /// The notes in the template folder that the vault's Templates settings name.
    var templates: [VaultItem] {
        Templates.list(in: tree, folder: config.templates.folder)
    }

    /// Edit › Insert Template: the template's properties join the note's, and the rest goes in at the caret, all
    /// as one step to undo. Its variables are filled in first, so a template can put `{{date}}` in a property.
    func insertTemplate(_ template: VaultItem) {
        guard let note = openNote, let target = EditorInsertion.target(for: note) else {
            NSSound.beep()
            return
        }
        let text: String
        do {
            text = try NoteStore.load(template.url).text
        } catch {
            errorMessage = "Couldn't read the template “\(template.name)”: \(error.localizedDescription)"
            return
        }
        let variables = TemplateVariables(title: note.item.name, date: Date(), settings: config.templates)
        let original = note.text
        let (merged, body) = Templates.insertion(of: variables.expand(text), into: original)
        let textView = target as? NSTextView
        let placement = textView.map {
            Templates.bodyPlacement(
                of: body, at: $0.selectedRange(), in: original, merged: merged, hidesHeadingMarkers: $0 is LiveTextView
            )
        }

        let undo = target.undoManager
        undo?.beginUndoGrouping()
        if let edit = TextEdit.change(from: original, to: merged) {
            note.replace([edit], actionName: "Insert Template")
        }
        if let textView, let placement, textView.string == merged {
            if placement.body.isEmpty {
                // Otherwise a caret at the top of the note stays above the properties the merge put there.
                textView.setSelectedRange(placement.selection)
            } else {
                // By range, not by moving the caret: the editor would snap a caret at a heading's line start back
                // past its hidden `#`.
                textView.insertText(placement.body, replacementRange: placement.selection)
                textView.breakUndoCoalescing()
            }
        } else {
            EditorInsertion.insert(body, into: target)
        }
        undo?.setActionName("Insert Template")
        undo?.endUndoGrouping()
    }

    /// Edit › Insert Current Date, in the Templates settings' date format.
    func insertCurrentDate() {
        insertAtCaret(TemplateVariables(title: "", date: Date(), settings: config.templates).formatted(config.templates.dateFormat))
    }

    /// Edit › Insert Current Time, in the Templates settings' time format.
    func insertCurrentTime() {
        insertAtCaret(TemplateVariables(title: "", date: Date(), settings: config.templates).formatted(config.templates.timeFormat))
    }

    private func insertAtCaret(_ text: String) {
        guard let note = openNote, let target = EditorInsertion.target(for: note) else {
            NSSound.beep()
            return
        }
        EditorInsertion.insert(text, into: target)
    }
}

/// Puts text in the open note at the caret, by sending `insertText:` to the view that takes typing there: the
/// editor, or a selected embed, which types on the line after itself.
enum EditorInsertion {
    /// The view with the keyboard in the main window when it types into `note`. When the keyboard is elsewhere,
    /// as in the sidebar, the note's editor takes it back, with its caret where it was.
    static func target(for note: NoteSession) -> NSResponder? {
        guard let window = NSApp.mainWindow ?? NSApp.windows.first(where: \.isVisible) else { return nil }
        if let responder = window.firstResponder, typesInto(note, responder) {
            return responder
        }
        guard let editor = window.contentView.flatMap({ editorView(showing: note, in: $0) }) else { return nil }
        window.makeFirstResponder(editor)
        return editor
    }

    static func insert(_ text: String, into target: NSResponder) {
        guard !text.isEmpty else { return }
        target.insertText(text)
        // The next keystroke starts its own undo step rather than joining the inserted text's.
        (target as? NSTextView)?.breakUndoCoalescing()
    }

    private static func typesInto(_ note: NoteSession, _ responder: NSResponder) -> Bool {
        if responder is EditorWidgetView { return true }
        guard let textView = responder as? NSTextView else { return false }
        return isEditor(textView, showing: note)
    }

    private static func isEditor(_ textView: NSTextView, showing note: NoteSession) -> Bool {
        textView.isEditable && !textView.isFieldEditor && textView.string == note.text
    }

    private static func editorView(showing note: NoteSession, in view: NSView) -> NSTextView? {
        if let textView = view as? NSTextView, isEditor(textView, showing: note) {
            return textView
        }
        for subview in view.subviews {
            if let found = editorView(showing: note, in: subview) { return found }
        }
        return nil
    }
}
