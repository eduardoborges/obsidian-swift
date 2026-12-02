import AppKit
import VaultKit

extension EditorWidgetHost {
    /// Format › Insert Table: an empty table under the caret's line, as Obsidian's command writes it, with the
    /// keyboard in its first header cell. With a cell being edited, the table goes under that cell's table.
    func insertTable() {
        guard let textView else { return }
        let edited = widgets.lazy.compactMap { $0.view.content as? TableWidgetContent }.first { $0.editing != nil }
        // Ends the editing of a cell, which can change the note.
        textView.window?.makeFirstResponder(textView)
        guard pendingEdit() == nil, !textView.hasMarkedText() else {
            NSSound.beep()
            return
        }
        var selection = textView.selectedRange()
        if let edited, let span = tableWidget(edited)?.span {
            // The table's last line, which ends with its last line break.
            selection = NSRange(location: max(NSMaxRange(span.range) - 1, span.range.location), length: 0)
        }
        let (edit, start) = MarkdownTable.insertion(below: selection, in: textView.string as NSString)
        let caret = NSRange(location: edit.caret ?? NSMaxRange(edit.range), length: 0)
        guard replaceText(edit, selection: caret, actionName: "Insert Table") else { return }
        textView.scrollRangeToVisible(caret)
        editFirstCell(ofTableAt: start)
    }

    /// Gives the keyboard to the first header cell of the table drawn from `start`, as after Insert Table.
    func editFirstCell(ofTableAt start: Int) {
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
