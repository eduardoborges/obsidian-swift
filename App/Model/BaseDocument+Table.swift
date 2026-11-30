import Foundation
import VaultKit

/// What the table itself changes in the base: the summaries a column's menu adds and its columns' widths.
extension BaseDocument {
    /// A summary being defined in Add Summary: its name and its formula over the column's `values`.
    struct SummaryDraft: Equatable {
        var name = ""
        var formula = ""

        var canSave: Bool {
            !name.trimmingCharacters(in: .whitespaces).isEmpty
                && !formula.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && FormulaPreview.problem(in: formula) == nil
        }
    }

    /// Opens Add Summary on the column `key`. A draft left there before comes back.
    func openSummaryEditor(for key: String) {
        guard canChangeBase, table?.columns.contains(where: { $0.key == key }) == true else { return }
        if editing != nil, !commitEdit() {
            cancelEdit()
        }
        if summaryDrafts[key] == nil {
            summaryDrafts[key] = SummaryDraft()
        }
        summaryEditor = key
    }

    /// Defines the summary in the base and shows it under the column, as one step for Undo. The editor stays open
    /// when the base can't be written, so nothing typed is lost.
    func saveSummary() {
        guard let key = summaryEditor, let draft = summaryDrafts[key], draft.canSave else { return }
        let index = viewIndex
        let saved = changeBase("Add Summary", unsaved: "the summary wasn't added") {
            try BaseFileWriter.addingSummary(draft.name, formula: draft.formula, forColumn: key, inView: index, of: $0)
        }
        if saved != nil {
            summaryDrafts[key] = nil
            summaryEditor = nil
        }
    }

    /// Cancel, or Escape: the draft goes.
    func cancelSummary() {
        guard let key = summaryEditor else { return }
        summaryDrafts[key] = nil
        summaryEditor = nil
    }

    /// A click outside the editor closes it and keeps the draft for the next time it opens.
    func closeSummaryEditor() {
        summaryEditor = nil
    }

    /// The summary the draft gives over the column's values on screen.
    func summaryPreview(of draft: SummaryDraft, column key: String) -> FormulaPreview? {
        guard let query, let table, let index = table.columns.firstIndex(where: { $0.key == key }) else { return nil }
        return query.summaryPreview(draft.formula, of: table.rows.map { $0.cells[index] })
    }

    /// Completions for a summary's formula, which works on `values`.
    func summarySuggestions(for text: String) -> [FormulaCompletion] {
        FormulaCompletion.suggestions(for: text, properties: ["values"], formulas: [])
    }

    /// Whether a summary the base defines already has this name, which saving gives the new formula.
    func definesSummary(named name: String) -> Bool {
        base?.summaries[name.trimmingCharacters(in: .whitespaces)] != nil
    }
}

// MARK: Column widths

extension BaseDocument {
    static let minimumColumnWidth = BaseFile.View.minimumColumnWidth

    /// The width the view gives column `key`, or `nil` for the table's own.
    func columnWidth(of key: String) -> Int? {
        isEmbedded ? embeddedColumnWidths[viewIndex]?[key] : currentView?.columnWidth(of: key)
    }

    /// The width column `key` has while nothing drags it: the view's, or else the table's own.
    func restingColumnWidth(of key: String) -> Int {
        columnWidth(of: key) ?? (key == "file.name" ? 180 : 110)
    }

    /// Gives column `key` a width, or its own width back for `nil`. A base on its own keeps it in the view's
    /// `columnSize`, where Obsidian keeps it, as one step for Undo. An embed keeps it until it goes away.
    func setColumnWidth(_ width: Int?, forColumn key: String) {
        let width = width.map { max($0, Self.minimumColumnWidth) }
        guard !isEmbedded else {
            embeddedColumnWidths[viewIndex, default: [:]][key] = width
            return
        }
        guard width != currentView?.columnSize[key] else { return }
        let index = viewIndex
        changeBase(width == nil ? "Reset Column Size" : "Resize Column", unsaved: "the column's width wasn't saved") {
            try BaseFileWriter.settingColumnWidth(width, forColumn: key, inView: index, of: $0)
        }
    }
}

// MARK: Column order

extension BaseDocument {
    /// Where column `key` is in the view's `order`, which is also its place in the table.
    private func orderIndex(of key: String) -> Int? {
        currentView?.order.firstIndex { BaseFile.columnKey($0) == BaseFile.columnKey(key) }
    }

    /// Whether the view lists its columns, so they can move. A view without `order` shows only the name.
    var canReorderColumns: Bool {
        canChangeBase && (currentView?.order.count ?? 0) > 1
    }

    /// Moves column `key` just before column `target`, or just after it, as dropping a header on the left or the
    /// right half of another does.
    @discardableResult
    func moveColumn(_ key: String, beside target: String, after: Bool) -> Bool {
        guard canReorderColumns, let source = orderIndex(of: key), let targetIndex = orderIndex(of: target) else { return false }
        // `moveColumn(from:to:)` takes the column out before putting it back, so any place after it shifts down by one.
        let insertion = after ? targetIndex + 1 : targetIndex
        let destination = insertion > source ? insertion - 1 : insertion
        guard destination != source else { return false }
        moveColumn(from: source, to: destination)
        return true
    }

    /// Moves column `key` one place left (`-1`) or right (`1`).
    func moveColumn(_ key: String, by offset: Int) {
        guard let source = orderIndex(of: key), let count = currentView?.order.count, (0..<count).contains(source + offset) else { return }
        moveColumn(from: source, to: source + offset)
    }

    /// Whether the view lists column `key` in its `order`, so Hide Column can take it out.
    func canHideColumn(_ key: String) -> Bool {
        canChangeBase && orderIndex(of: key) != nil
    }

    /// Whether column `key` can move one place that way.
    func canMoveColumn(_ key: String, by offset: Int) -> Bool {
        guard canReorderColumns, let source = orderIndex(of: key), let count = currentView?.order.count else { return false }
        return (0..<count).contains(source + offset)
    }
}
