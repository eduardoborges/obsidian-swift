import AppKit
import SwiftUI
import VaultKit

/// A base as a Notion-style table: one row per note, one column per property or formula, and the
/// view's summaries in a row under the columns. A click on a property cell edits it in place. A cards, list or
/// kanban view draws in its own layout under the same toolbar.
struct BaseView: View {
    let document: BaseDocument
    let vault: VaultModel
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        Group {
            if let loadError = document.loadError {
                ContentUnavailableView {
                    Label("Can't Open This Base", systemImage: "tablecells.badge.ellipsis")
                } description: {
                    Text(loadError)
                } actions: {
                    Button("Show Source") { vault.showsBaseSource = true }
                        .help("Edit the base's YAML (⇧⌘E)")
                }
            } else if let base = document.base, let table = document.table {
                VStack(alignment: .leading, spacing: 0) {
                    BaseToolbar(document: document, vault: vault)
                    if let note = document.viewTypeNote {
                        WarningLine(text: note)
                    }
                    if let editError = document.editError {
                        Label(editError, systemImage: "exclamationmark.circle.fill")
                            .font(.callout)
                            .foregroundStyle(.red)
                            .padding(.horizontal, 20)
                            .padding(.bottom, 6)
                    }
                    ForEach(base.problems + table.problems, id: \.self) { problem in
                        WarningLine(text: problem)
                    }
                    Divider()
                    Group {
                        if document.layoutKind == .table {
                            tableView(table)
                        } else {
                            BaseLayoutContent(table: table, document: document, vault: vault)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        }
                    }
                    // Over the table rather than in its place, so the headers stay, and so does a formula editor hung off one.
                    .overlay {
                        if table.rows.isEmpty, !document.searchText.isEmpty {
                            ContentUnavailableView.search(text: document.searchText)
                        } else if table.rows.isEmpty, document.currentView?.groupOrder != nil, document.allGroups?.isEmpty == false {
                            ContentUnavailableView {
                                Label("No Groups Shown", systemImage: "square.stack.3d.up.slash")
                            } description: {
                                Text("The view's manual group order hides every group.")
                            } actions: {
                                Button("Choose Groups…") { document.openPanel = .group }
                            }
                        } else if table.rows.isEmpty, document.layoutKind != .table,
                                  // A board keeps its columns, which take drops and new notes, even with no cards.
                                  document.kanban.map({ $0.grouping != .none && $0.columns.isEmpty }) ?? true {
                            ContentUnavailableView {
                                Label("No Notes", systemImage: document.layoutKind.symbol)
                            } description: {
                                Text("No files pass this view's filters.")
                            }
                        }
                    }
                }
            } else if document.base?.views.isEmpty == true {

                ContentUnavailableView {
                    Label("No Views", systemImage: "tablecells")
                } description: {
                    Text("This base has no views yet.")
                } actions: {
                    Menu("Add View") {
                        ForEach(BaseViewKind.allCases) { kind in
                            Button(kind.title, systemImage: kind.symbol) { document.addView(kind) }
                        }
                    }
                    .fixedSize()
                }
            } else {
                ProgressView()
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
        .columnResizeAlert(document: document)
        .task(id: document.item.path) {
            if document.undoManager == nil {
                // The window's stack may still hold typing from the note shown before. Its text view is gone,
                // so undoing that would change nothing on screen. A note clears the stack the same way.
                undoManager?.removeAllActions()
            }
            document.undoManager = undoManager
            await document.load()
        }
        .onChange(of: undoManager) { _, undoManager in
            document.undoManager = undoManager
        }
        // The error line shows up without taking focus, so VoiceOver reads it out. After a delete it's what
        // says which formulas still use the deleted one, and that Undo brings it back.
        .onChange(of: document.editError) { _, message in
            if let message { AccessibilityNotification.Announcement(message).post() }
        }
        // Notes may have changed in another app, so the table catches up when this one comes back.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await document.load() }
        }
        // A file changed on disk, in this app or another.
        .onChange(of: vault.indexGeneration) {
            Task { await document.load() }
        }
    }

    private func tableView(_ table: BaseTable) -> some View {
        ScrollViewReader { proxy in
            BaseTableView(table: table, document: document, vault: vault)
                // The menu can open the formula editor on a column scrolled out of sight.
                .onChange(of: document.formulaEditor) { _, target in
                    if let target { proxy.scrollTo(target.anchor) }
                }
                // The keyboard can move onto a cell out of sight.
                .onChange(of: document.selection?.active) {
                    if let cell = document.activeCell { proxy.scrollTo(BaseTableView.cellAnchor(for: cell)) }
                }
                // Base › Summarize can open Add Summary on a column out of sight too.
                .onChange(of: document.summaryEditor) { _, key in
                    if let key { proxy.scrollTo(BaseTableView.headerAnchor(for: key)) }
                }
                // Undo and Redo can change a column out of sight. The table gets the column in
                // this update, so the scroll waits for the next one.
                .onChange(of: document.revealed) { _, revealed in
                    if let anchor = revealed?.location.anchor { Task { proxy.scrollTo(anchor) } }
                }
        }
    }
}

/// A warning over the table. Only the symbol is orange: orange text on a light background is too faint to read.
private struct WarningLine: View {
    let text: String

    var body: some View {
        Label {
            Text(text)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        }
        .font(.callout)
        .padding(.horizontal, 20)
        .padding(.bottom, 6)
    }
}

struct BaseTableView: View {
    let table: BaseTable
    let document: BaseDocument
    let vault: VaultModel
    private let alignments: [String: Alignment]
    @FocusState private var focus: BaseTableFocus?
    /// The width of a column while its header's edge is being dragged.
    @State private var liveWidths: [String: CGFloat] = [:]
    /// The header a dragged header is over.
    @State private var columnDropTarget: String?
    /// The row under the pointer, which shows its Delete button.
    @State private var hoveredRow: String?

    init(table: BaseTable, document: BaseDocument, vault: VaultModel) {
        self.table = table
        self.document = document
        self.vault = vault
        alignments = Dictionary(uniqueKeysWithValues: table.columns.map { column in
            (column.key, table.numericColumns.contains(column.key) ? Alignment.trailing : .leading)
        })
    }

    var body: some View {
        if document.isEmbedded {
            // An embed is as tall as its rows, as in Obsidian, plus the scroll bar when the columns overflow. The note
            // around it does the vertical scrolling, keyboard included.
            scrollingGrid
                .fixedSize(horizontal: false, vertical: true)
        } else {
            scrollingGrid
                .baseTableKeyboard(document: document, vault: vault, focus: $focus)
        }
    }

    private var scrollingGrid: some View {
        ScrollView(document.isEmbedded ? .horizontal : [.horizontal, .vertical]) {
            Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                GridRow {
                    ForEach(table.columns) { column in
                        ColumnHeader(column: column, document: document, vault: vault)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .cell(width: width(of: column), alignment: alignment(of: column))
                            .contentShape(Rectangle())
                            .reorderableColumn(column, document: document, dropTarget: $columnDropTarget)
                            .contextMenu {
                                if document.canChangeBase {
                                    ColumnHeaderMenu(column: column, document: document)
                                }
                            }
                            .summaryEditor(for: column, document: document, vault: vault)
                            .id(Self.headerAnchor(for: column.key))
                            .overlay(alignment: .trailing) {
                                ColumnResizeHandle(
                                    column: column, width: restingWidth(of: column), document: document,
                                    liveWidth: Binding(get: { liveWidths[column.key] }, set: { liveWidths[column.key] = $0 })
                                )
                            }
                    }
                    if document.canChangeBase {
                        AddFormulaButton(document: document, vault: vault)
                            .padding(.horizontal, 8)
                    }
                }
                Divider()

                if let groups = table.groups {
                    ForEach(Array(groups.enumerated()), id: \.element.id) { groupIndex, group in
                        let isCollapsed = document.foldedGroups.contains(group.id)
                        GridRow {
                            GroupHeader(group: group, isCollapsed: isCollapsed, vault: vault) {
                                if isCollapsed { document.foldedGroups.remove(group.id) } else { document.foldedGroups.insert(group.id) }
                            }
                            .gridCellColumns(table.columns.count)
                        }
                        // A group's totals sit at its top, as in Obsidian, so they show while it's folded too.
                        if table.showsGroupSummaries {
                            GridRow {
                                ForEach(Array(table.columns.enumerated()), id: \.element.id) { index, column in
                                    GroupSummaryCell(summary: group.summaries[index])
                                        .cell(width: width(of: column), alignment: alignment(of: column))
                                }
                            }
                        }
                        Divider()
                        if !isCollapsed {
                            rows(group.rows, inGroup: groupIndex)
                            if document.canAddRowsInGroups {
                                newRow(inGroup: group.value)
                            }
                        }
                    }
                    if !document.canAddRowsInGroups {
                        newRow(inGroup: nil)
                    }
                } else {
                    rows(table.rows, inGroup: 0)
                    newRow(inGroup: nil)
                }

                // The summary bar shows once a column has a summary, as in Obsidian. A header's Summarize menu adds one.
                if table.summaries.contains(where: { $0 != nil }) {
                    summaryRow
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, document.isEmbedded ? 4 : 20)
        }
        // The text field shows up in the same update that starts the edit, so focus moves on the next one.
        .onChange(of: document.editing) { _, cell in
            if let cell { Task { focus = .cell(cell) } }
        }
        // Clicking away from a cell saves it, as in Notion.
        .onChange(of: focus) { previous, current in
            if case .cell(let cell) = previous, current != previous, document.editing == cell {
                document.commitEdit()
            }
        }
    }

    private var summaryRow: some View {
        GridRow {
            ForEach(Array(table.columns.enumerated()), id: \.element.id) { index, column in
                SummaryCell(summary: table.summaries[index], column: column, document: document)
                    .cell(width: width(of: column), alignment: alignment(of: column))
                    .id(SummaryCell.anchor(for: column.key))
            }
        }
    }

    private func rows(_ rows: [BaseTable.Row], inGroup group: Int) -> some View {
        ForEach(Array(rows.enumerated()), id: \.element.id) { rowIndex, row in
            GridRow {
                ForEach(Array(table.columns.enumerated()), id: \.element.id) { index, column in
                    let cell = BaseDocument.Cell(path: row.item.path, key: column.key)
                    BaseCell(
                        cell: cell,
                        position: BaseCellSelection.Position(group: group, row: rowIndex, column: index),
                        value: row.cells[index],
                        row: row,
                        column: column,
                        alignment: alignment(of: column),
                        document: document,
                        vault: vault,
                        focus: $focus
                    )
                    .cell(width: width(of: column), alignment: alignment(of: column))
                    .selectableCell(
                        at: BaseCellSelection.Position(group: group, row: rowIndex, column: index),
                        cell: cell, document: document, focus: $focus
                    )
                    .id(Self.cellAnchor(for: cell))
                    .onHover { hovering in hover(row, hovering) }
                    .contextMenu { rowMenu(for: row) }
                }
                if document.canDeleteRows {
                    deleteButton(for: row)
                }
            }
            Divider()
        }
    }

    private func hover(_ row: BaseTable.Row, _ hovering: Bool) {
        if hovering {
            hoveredRow = row.item.path
        } else if hoveredRow == row.item.path {
            hoveredRow = nil
        }
    }

    @ViewBuilder private func rowMenu(for row: BaseTable.Row) -> some View {
        if document.canDeleteRows {
            let rows = document.rowsToDelete(for: row)
            Button(rows.count > 1 ? "Delete \(rows.count) Notes" : "Delete") { document.delete(rows) }
                .disabled(rows.isEmpty)
        }
    }

    /// The trash button at the end of a row, which shows while the pointer is on the row. VoiceOver reaches it
    /// as the row's Delete action.
    private func deleteButton(for row: BaseTable.Row) -> some View {
        let isShown = hoveredRow == row.item.path && document.canDelete(row)
        return Button {
            document.delete([row])
        } label: {
            Image(systemName: "trash")
                .foregroundStyle(.secondary)
                .frame(width: 20, height: 16)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Delete \(row.item.name)")
        .accessibilityLabel("Delete \(row.item.name)")
        .opacity(isShown ? 1 : 0)
        .disabled(!document.canDelete(row))
        .padding(.horizontal, 6)
        .onHover { hovering in hover(row, hovering) }
    }

    /// The New row under the rows of the table, or of a group, which makes a note in the view without opening it.
    /// A group's note takes the group's value.
    @ViewBuilder private func newRow(inGroup value: BaseValue?) -> some View {
        if document.canAddRows {
            GridRow {
                Button {
                    vault.addRow(to: document, inGroup: value)
                } label: {
                    Label("New", systemImage: "plus")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 16, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(value.map { "Make a note in “\($0.isEmpty ? "No value" : $0.text)”" } ?? "Make a note in this view")
                .padding(.horizontal, 8)
                .padding(.vertical, 7)
                .gridCellColumns(table.columns.count)
            }
            Divider()
        }
    }

    /// The id to scroll to when the keyboard moves onto a cell.
    static func cellAnchor(for cell: BaseDocument.Cell) -> String {
        "cell:" + cell.path + "\u{1F}" + cell.key
    }

    /// The id to scroll to before a popover opens on a column's header.
    static func headerAnchor(for key: String) -> String {
        "header:" + key
    }

    /// The width being dragged, or else the column's resting width.
    private func width(of column: BaseTable.Column) -> CGFloat {
        liveWidths[column.key] ?? restingWidth(of: column)
    }

    /// The width the view saves for the column, or the table's own. A drag adds to this, not to the width it has
    /// already dragged to.
    private func restingWidth(of column: BaseTable.Column) -> CGFloat {
        CGFloat(document.restingColumnWidth(of: column.key))
    }

    private func alignment(of column: BaseTable.Column) -> Alignment {
        alignments[column.key] ?? .leading
    }
}

private struct BaseCell: View {
    let cell: BaseDocument.Cell
    let position: BaseCellSelection.Position
    let value: BaseValue
    let row: BaseTable.Row
    let column: BaseTable.Column
    let alignment: Alignment
    let document: BaseDocument
    let vault: VaultModel
    var focus: FocusState<BaseTableFocus?>.Binding

    @State private var isHovered = false

    var body: some View {
        if column.key == "file.name" {
            Button {
                vault.reveal(row.item)
            } label: {
                Label(row.item.name, systemImage: row.item.kind == .note ? "doc.text" : "doc")
                    .lineLimit(1)
            }
            .buttonStyle(.plain)
            .help("Open \(row.item.name)")
        } else if document.editing == cell, document.editingType(of: cell) != .checkbox {
            editor
        } else if let source = document.sourceProperty(of: row, column: column) {
            BaseValueView(value: value, vault: vault, source: row.item.path, isTags: isTags)
                .help("Double-click to edit \(source), the property this formula shows.")
                .accessibilityAction(named: "Edit \(source)") {
                    document.select(position)
                    document.editSource(of: cell)
                }
        } else if !document.isEditable(value, column: column, row: row) {
            BaseValueView(value: value, vault: vault, source: row.item.path, isTags: isTags)
                .help(readOnlyHelp)
        } else if document.columnTypes[column.key] == .checkbox {
            let isOn = value == .bool(true)
            Button {
                document.select(position)
                document.toggle(cell)
                returnToTable()
            } label: {
                Image(systemName: isOn ? "checkmark.square.fill" : "square")
                    .foregroundStyle(isOn ? Color.accentColor : .secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(column.title)
            .accessibilityValue(isOn ? "On" : "Off")
        } else {
            BaseValueView(value: value, vault: vault, source: row.item.path, isTags: isTags)
                .frame(maxWidth: .infinity, minHeight: 16, alignment: alignment)
                .contentShape(Rectangle())
                .onTapGesture { click() }
                .background(RoundedRectangle(cornerRadius: 4).fill(isHovered ? Color.primary.opacity(0.06) : .clear).padding(-4))
                .onHover { isHovered = $0 }
                .accessibilityAddTraits(.isButton)
                .accessibilityHint("Edits \(column.title)")
        }
    }

    /// The field of the cell being edited, which for a formula edits the property it shows.
    @ViewBuilder private var editor: some View {
        if let type = document.editingType(of: cell), type == .date || type == .dateTime {
            BaseDateField(cell: cell, title: column.title, type: type, document: document, focus: focus)
        } else {
            @Bindable var document = document
            TextField(column.title, text: $document.draft, prompt: Text(prompt))
                .labelsHidden()
                .textFieldStyle(.plain)
                .multilineTextAlignment(alignment == .trailing ? .trailing : .leading)
                .focused(focus, equals: .cell(cell))
                .onSubmit {
                    if document.commitEdit() { returnToTable() }
                }
                .cellEditingKeys(document: document, focus: focus)
                // Notes after `[[`, and tags in a tags column.
                .cellSuggestions(for: cell, document: document)
                .padding(.horizontal, 4)
                .background(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.accentColor, lineWidth: 1.5))
        }
    }

    private var isTags: Bool {
        column.key == "file.tags" || document.columnTypes[column.key] == .tags
    }

    private func click() {
        if !document.click(cell, at: position, extending: NSEvent.modifierFlags.contains(.shift)) {
            returnToTable()
        }
    }

    /// The keyboard goes back to the table once the cell is saved or let go, so the arrows move on from it.
    private func returnToTable() {
        if !document.isEmbedded { focus.returnToTable() }
    }

    private var readOnlyHelp: String {
        if !column.isProperty { return "The base works this out, so it can't be edited here." }
        if row.item.kind == .note, row.item.path == vault.openNote?.item.path { return "This is the note open here. Edit it in the note." }
        return "This value can't be written back exactly from here (a list item with a comma, say). Edit it in the note."
    }

    private var prompt: String {
        switch document.editingType(of: cell) {
        case .date: "YYYY-MM-DD"
        case .dateTime: "YYYY-MM-DD HH:mm"
        case .list, .tags: "a, b, c"
        default: ""
        }
    }
}

/// A value as a cell draws it. `source` is the note the row stands for, which links resolve from, and `isTags`
/// draws a list's text as tags, for a tags column.
struct BaseValueView: View {
    let value: BaseValue
    let vault: VaultModel
    var source: String? = nil
    var isTags = false

    var body: some View {
        switch value {
        case .null:
            Text("")
        case .bool(let isOn):
            Image(systemName: isOn ? "checkmark.square.fill" : "square")
                .foregroundStyle(isOn ? Color.accentColor : .secondary)
                .accessibilityLabel(isOn ? "Yes" : "No")
        case .number:
            Text(value.shownText())
                .monospacedDigit()
        case .date:
            Text(value.shownText())
                .lineLimit(1)
        case .string(let text) where isTags && !text.isEmpty:
            BaseTagPill(tag: text, vault: vault)
        case .list(let items):
            BaseListValue(items: items, vault: vault, source: source, isTags: isTags)
        case .link(let link):
            BaseLinkPill(link: link, vault: vault, source: source)
        case .file(let path):
            BaseFilePill(path: path, vault: vault)
        case .url(let address, let display):
            BaseURLValue(address: address, display: display, vault: vault, source: source)
        case .image(let source):
            BaseImageValue(source: source, vault: vault)
        case .icon(let name):
            BaseIconValue(name: name)
        case .html(let source):
            HTMLLabelView(label: HTMLLabel(source))
                // Links in the markup open the way a link in a note does, so `obsidian://` stays in the app.
                .environment(\.openURL, OpenURLAction { url in
                    vault.openLink(url.absoluteString, from: self.source)
                    return .handled
                })
        case .error(let message):
            Label("Error", systemImage: "exclamationmark.triangle.fill")
                .lineLimit(1)
                .foregroundStyle(.red)
                .help(message)
        default:
            Text(value.text)
                .lineLimit(1)
        }
    }
}

/// `html()` output: a colored label when a span with a background wraps it, as bases made in Obsidian do,
/// and styled text inside or without one.
private struct HTMLLabelView: View {
    let label: HTMLLabel

    var body: some View {
        if let background = label.background.flatMap(Self.color) {
            Text(Self.attributed(label.markup))
                .font(.caption.weight(.medium))
                .lineLimit(1)
                .padding(.horizontal, 8)
                .padding(.vertical, 2)
                .foregroundStyle(label.foreground.flatMap(Self.color) ?? .primary)
                .background(Capsule().fill(background))
        } else {
            Text(Self.attributed(label.markup))
                // `<br>` breaks the line.
                .lineLimit(label.markup.plainText.contains("\n") ? nil : 1)
        }
    }

    private static func attributed(_ markup: HTMLMarkup) -> AttributedString {
        markup.runs.reduce(into: AttributedString()) { result, run in
            var piece = AttributedString(run.text)
            var intent: InlinePresentationIntent = []
            if run.isBold { intent.insert(.stronglyEmphasized) }
            if run.isItalic { intent.insert(.emphasized) }
            if !intent.isEmpty { piece.inlinePresentationIntent = intent }
            if let foreground = run.foreground.flatMap(color) { piece.foregroundColor = foreground }
            if let background = run.background.flatMap(color) { piece.backgroundColor = background }
            piece.link = run.link
            result += piece
        }
    }

    private static func color(_ hex: String) -> Color? {
        HTMLLabel.rgb(hex).map { Color(red: $0.red, green: $0.green, blue: $0.blue) }
    }
}

/// The line above a group: its value and how many rows it has. The chevron folds the group.
struct GroupHeader: View {
    let group: BaseTable.Group
    let isCollapsed: Bool
    let vault: VaultModel
    let toggle: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Button(action: toggle) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .rotationEffect(.degrees(isCollapsed ? 0 : 90))
                    .frame(width: 14, height: 14)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .accessibilityLabel(isCollapsed ? "Expand group" : "Collapse group")

            if group.value.isEmpty {
                Text("Empty")
                    .foregroundStyle(.secondary)
            } else {
                BaseValueView(value: group.value, vault: vault)
                    .fontWeight(.semibold)
            }
            Text("\(group.rows.count)")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .monospacedDigit()
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .padding(.top, 14)
        .padding(.bottom, 6)
    }
}

/// A group's own total for one column, under the group's header.
private struct GroupSummaryCell: View {
    let summary: BaseTable.Summary?

    var body: some View {
        if let summary {
            Text(SummaryCell.text(for: summary.value))
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .help("\(summary.name): \(SummaryCell.text(for: summary.value))")
        } else {
            Text("")
        }
    }
}

/// The total under a column. A click opens the summaries that fit the column, as in Notion. A column without
/// one shows Calculate while the pointer is over it.
private struct SummaryCell: View {
    let summary: BaseTable.Summary?
    let column: BaseTable.Column
    let document: BaseDocument

    @State private var isHovered = false

    var body: some View {
        if !document.canChangeBase {
            // A base that can't change only shows its summaries. A column without one still takes a cell, or the
            // summaries after it would shift left.
            if summary != nil { label } else { Text("") }
        } else {
            Menu {
                SummaryMenuItems(column: column, document: document)
            } label: {
                label
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .onHover { isHovered = $0 }
            .accessibilityLabel("Summary of \(column.title)")
        }
    }

    @ViewBuilder private var label: some View {
        if let summary {
            // The label sits above the value so a long custom summary name doesn't push the value out.
            VStack(alignment: .trailing, spacing: 1) {
                Text(summary.name)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .truncationMode(.middle)
                Text(Self.text(for: summary.value))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .help("\(summary.name): \(Self.text(for: summary.value))")
        } else {
            Text("Calculate")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .opacity(isHovered ? 1 : 0)
        }
    }

    static func text(for value: BaseValue) -> String {
        switch value {
        case .number, .date: value.shownText()
        default: value.text
        }
    }

    static func anchor(for key: String) -> String {
        "summary:" + key
    }
}

extension BaseFile.ChangeLocation {
    /// The id to scroll to: the column's summary, or its header for a formula. Other headers have no id.
    var anchor: String? {
        guard let column else { return nil }
        if isSummary { return SummaryCell.anchor(for: column) }
        guard column.hasPrefix("formula.") else { return nil }
        return BaseDocument.FormulaTarget.formula(String(column.dropFirst("formula.".count))).anchor
    }
}

private extension View {
    func cell(width: CGFloat, alignment: Alignment) -> some View {
        frame(width: width - 16, alignment: alignment)
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
    }
}
