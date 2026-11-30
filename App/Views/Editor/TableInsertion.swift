import AppKit
import VaultKit

extension EditorWidgetHost {
    /// Format › Insert Table: an empty table at the caret, as Obsidian's command writes it, with the keyboard in its
    /// first header cell.
    func insertTable() {
        guard let textView else { return }
        // Ends the editing of a cell, which can change the note.
        textView.window?.makeFirstResponder(textView)
        guard pendingEdit() == nil, !textView.hasMarkedText() else {
            NSSound.beep()
            return
        }
        let (edit, start) = MarkdownTable.insertion(replacing: textView.selectedRange(), in: textView.string as NSString)
        let caret = NSRange(location: edit.caret ?? NSMaxRange(edit.range), length: 0)
        guard replaceText(edit, selection: caret, actionName: "Insert Table") else { return }
        textView.scrollRangeToVisible(caret)
        let content = widgets.first { widget in
            if case .table(let span) = widget.span { span.range.location == start } else { false }
        }?.view.content as? TableWidgetContent
        content?.edit(.init(row: 0, column: 0))
    }
}

extension LiveTextView {
    /// Format › Insert Table.
    @objc func insertTable(_ sender: Any?) {
        guard let coordinator = delegate as? VisualEditor.Coordinator else { return }
        coordinator.widgets.insertTable()
    }
}
