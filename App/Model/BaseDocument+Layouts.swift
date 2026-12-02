import Foundation
import VaultKit

/// What the cards, list and kanban layouts do besides showing rows. On a board, a card moves to another column, a
/// note can be made in a column, and the columns move or hide, as in Obsidian. Each is a method here, so the board,
/// its menus, the Base menu and `EditorDriver` share it.
extension BaseDocument {
    /// How the view on screen draws. A map view, which needs Obsidian's Maps plugin, and a type this app doesn't
    /// know draw as a table, with `viewTypeNote` over them.
    var layoutKind: BaseViewKind {
        currentView.flatMap { BaseViewKind(rawValue: $0.type) } ?? .table
    }

    /// The board for `view`. While a search narrows the cards, its columns stay where they were, as in Obsidian.
    func board(for view: BaseFile.View, table: BaseTable, query: BaseQuery) -> BaseKanban {
        BaseKanban(table: table, view: view, unsearched: searchText.isEmpty ? nil : query.table(for: view))
    }

    /// A column's name, as its header shows it. Obsidian calls the column of files without a value None.
    static func columnName(_ column: BaseKanban.Column) -> String {
        column.value.isEmpty ? "None" : column.value.text
    }

    // MARK: Settings

    /// The settings the view on screen draws with: its own, plus the value of a slider being dragged.
    var shownLayout: BaseFile.View.Layout {
        let layout = currentView?.layout ?? .init()
        return layoutPreview.map(layout.applying) ?? layout
    }

    /// Writes a setting of view `view`, the one on screen by default, into the base, as Obsidian's Configure view
    /// menu does. A setting for another view leaves the view on screen where it is.
    func setLayout(_ setting: BaseFile.View.Layout.Setting, inView view: Int? = nil) {
        let index = view ?? viewIndex
        changeBase(Self.actionName(of: setting), unsaved: "the setting wasn't saved", showing: index == viewIndex ? nil : viewIndex) {
            try BaseFileWriter.setting(setting, inView: index, of: $0)
        }
    }

    /// Writes the separator typed in the Views popover into the view it was typed for. The field saves it on Return,
    /// when it lets go of the keyboard and when it closes, and `changeBase` saves it before any other change, while
    /// that view is still where the draft says.
    func saveSeparatorDraft() {
        guard let draft = separatorDraft else { return }
        separatorDraft = nil
        guard let views = base?.views, views.indices.contains(draft.view), views[draft.view].layout.listSeparator != draft.text else { return }
        setLayout(.separator(draft.text), inView: draft.view)
    }

    private static func actionName(of setting: BaseFile.View.Layout.Setting) -> String {
        switch setting {
        case .cardSize: "Change Card Size"
        case .columnWidth: "Change Column Width"
        case .imageAspectRatio: "Change Image Aspect Ratio"
        case .image: "Change Image Property"
        case .imageFitsInside: "Change Image Fit"
        case .markers: "Change Markers"
        case .indentsProperties: "Change Indent Properties"
        case .separator: "Change Property Separator"
        }
    }

    /// The columns the image property can be: the notes' properties, the base's formulas and `file.file`, as Obsidian
    /// offers them.
    var imageChoices: [String] {
        columnChoices.filter { !$0.hasPrefix("file.") } + ["file.file"]
    }

    // MARK: Cards

    /// Whether `row`'s card can go to another column: what the board allows, minus the note open in the window,
    /// whose unsaved typing a property write would run into. A folder move saves that note first, so it can go.
    func canMoveCard(_ row: BaseTable.Row) -> Bool {
        guard let kanban, kanban.canMove(row) else { return false }
        if case .property = kanban.grouping, row.item.path == vault.openNote?.item.path { return false }
        return true
    }

    /// The columns the card of the file at `path` can move to: every column but its own, or none when it can't move.
    func destinations(forCard path: String) -> [BaseKanban.Column] {
        guard let kanban, let row = table?.rows.first(where: { $0.item.path == path }), canMoveCard(row) else { return [] }
        let current = kanban.column(holding: path)?.id
        return kanban.columns.filter { $0.id != current }
    }

    /// Moves the card of the file at `path` to the column `id`, as dropping it there does. Under a property grouping
    /// the note takes the column's value, as one step for Undo, and the None column takes the property out. Under
    /// `file.folder` the file moves to the column's folder and its links are updated, as a move in the sidebar does.
    @discardableResult
    func moveCard(_ path: String, toColumn id: String) -> Bool {
        guard let kanban, let column = kanban.columns.first(where: { $0.id == id }),
              let row = table?.rows.first(where: { $0.item.path == path }), canMoveCard(row),
              kanban.column(holding: path)?.id != id else { return false }
        switch kanban.grouping {
        case .property(let key):
            let value = BaseKanban.propertyValue(for: column.value, type: propertyType(of: key))
            write([(Cell(path: path, key: key), value)], actionName: "Move Card")
            return true
        case .folder:
            guard let folder = BaseKanban.folder(for: column.value), folder.isEmpty || vault.tree.folderPaths.contains(folder) else {
                editError = "There's no folder “\(Self.columnName(column))” in this vault to move “\(row.item.name)” to."
                return false
            }
            let item = row.item
            Task { await vault.move(item, toFolder: folder) }
            return true
        case .none, .readOnly:
            return false
        }
    }

    // MARK: Columns

    /// Whether the board's columns can be dragged into another order, which writes `groupOrder`.
    var canMoveBoardColumns: Bool {
        kanban?.canEdit == true && canChangeBase
    }

    /// Whether Hide Column can take a column out of `groupOrder`.
    var canHideBoardColumns: Bool {
        kanban?.canEdit == true && canChangeBase
    }

    /// Whether a note can be made in a column, with the column's value or in its folder.
    var canCreateInColumns: Bool {
        kanban?.canEdit == true && base != nil
    }

    /// Moves the column at `source` to `destination`, its index after the move.
    func moveBoardColumn(from source: Int, to destination: Int) {
        guard canMoveBoardColumns, let kanban, let order = kanban.groupOrder(moving: source, to: destination) else { return }
        let index = viewIndex
        changeBase("Move Column", unsaved: "the column order wasn't saved") {
            try BaseFileWriter.settingGroupOrder(order, inView: index, of: $0)
        }
    }

    /// Moves column `id` just before column `target`, or just after it, as dropping its header on the left or the
    /// right half of another column does.
    @discardableResult
    func moveBoardColumn(_ id: String, beside target: String, after: Bool) -> Bool {
        guard let columns = kanban?.columns, let source = columns.firstIndex(where: { $0.id == id }),
              let targetIndex = columns.firstIndex(where: { $0.id == target }) else { return false }
        // The move takes the column out before putting it back, so any place after it shifts down by one.
        let insertion = after ? targetIndex + 1 : targetIndex
        let destination = insertion > source ? insertion - 1 : insertion
        guard destination != source else { return false }
        moveBoardColumn(from: source, to: destination)
        return true
    }

    /// Hides the column at `position`, writing every other column into `groupOrder`. The Group popover shows it again.
    func hideBoardColumn(at position: Int) {
        guard canHideBoardColumns, let order = kanban?.groupOrder(hiding: position) else { return }
        let index = viewIndex
        changeBase("Hide Column", unsaved: "the column wasn't hidden") {
            try BaseFileWriter.settingGroupOrder(order, inView: index, of: $0)
        }
    }

    /// Makes a note in the column `id`, as its + button does: with the column's value, or in its folder.
    func createNote(inColumn id: String) {
        guard canCreateInColumns, let column = kanban?.columns.first(where: { $0.id == id }) else { return }
        vault.createNote(inViewOf: self, column: column)
    }
}
