import AppKit
import SwiftUI
import VaultKit

// MARK: - Actions

/// What a table cell's context menu and Format › Table do, to the cell's row or column.
enum TableAction: CaseIterable {
    case addRowAbove, addRowBelow, moveRowUp, moveRowDown, deleteRow
    case addColumnBefore, addColumnAfter, moveColumnLeft, moveColumnRight, deleteColumn
    case sortAscending, sortDescending
    case alignLeft, alignCenter, alignRight

    /// As the menus list them, with a separator between groups.
    static let groups: [[TableAction]] = [
        [.addRowAbove, .addRowBelow, .moveRowUp, .moveRowDown, .deleteRow],
        [.addColumnBefore, .addColumnAfter, .moveColumnLeft, .moveColumnRight, .deleteColumn],
        [.sortAscending, .sortDescending],
        [.alignLeft, .alignCenter, .alignRight],
    ]

    var title: String {
        switch self {
        case .addRowAbove: "Add Row Above"
        case .addRowBelow: "Add Row Below"
        case .moveRowUp: "Move Row Up"
        case .moveRowDown: "Move Row Down"
        case .deleteRow: "Delete Row"
        case .addColumnBefore: "Add Column Before"
        case .addColumnAfter: "Add Column After"
        case .moveColumnLeft: "Move Column Left"
        case .moveColumnRight: "Move Column Right"
        case .deleteColumn: "Delete Column"
        case .sortAscending: "Sort Ascending"
        case .sortDescending: "Sort Descending"
        case .alignLeft: "Align Left"
        case .alignCenter: "Align Center"
        case .alignRight: "Align Right"
        }
    }

    /// The name Edit › Undo gives the change.
    var undoName: String {
        switch self {
        case .addRowAbove, .addRowBelow: "Add Row"
        case .moveRowUp, .moveRowDown: "Move Row"
        case .deleteRow: "Delete Row"
        case .addColumnBefore, .addColumnAfter: "Add Column"
        case .moveColumnLeft, .moveColumnRight: "Move Column"
        case .deleteColumn: "Delete Column"
        case .sortAscending, .sortDescending: "Sort Table"
        case .alignLeft, .alignCenter, .alignRight: "Align Column"
        }
    }

    var alignment: MarkdownTable.Alignment? {
        switch self {
        case .alignLeft: .left
        case .alignCenter: .center
        case .alignRight: .right
        default: nil
        }
    }

    /// The header row can't move or be deleted, and a table keeps at least one column.
    func isEnabled(at cell: MarkdownTable.Position, rows: Int, columns: Int) -> Bool {
        switch self {
        case .addRowAbove, .deleteRow: cell.row >= 1
        case .moveRowUp: cell.row >= 2
        case .moveRowDown: cell.row >= 1 && cell.row < rows - 1
        case .moveColumnLeft: cell.column > 0
        case .moveColumnRight: cell.column < columns - 1
        case .deleteColumn: columns > 1
        case .sortAscending, .sortDescending: rows > 2
        case .addRowBelow, .addColumnBefore, .addColumnAfter, .alignLeft, .alignCenter, .alignRight: true
        }
    }

    func edit(_ table: MarkdownTable, at cell: MarkdownTable.Position) -> TextEdit? {
        switch self {
        case .addRowAbove: table.insertingRow(at: cell.row)
        case .addRowBelow: table.insertingRow(at: cell.row + 1)
        case .moveRowUp: table.movingRow(cell.row, to: cell.row - 1)
        case .moveRowDown: table.movingRow(cell.row, to: cell.row + 1)
        case .deleteRow: table.deletingRow(cell.row)
        case .addColumnBefore: table.insertingColumn(at: cell.column)
        case .addColumnAfter: table.insertingColumn(at: cell.column + 1)
        case .moveColumnLeft: table.movingColumn(cell.column, to: cell.column - 1)
        case .moveColumnRight: table.movingColumn(cell.column, to: cell.column + 1)
        case .deleteColumn: table.deletingColumn(cell.column)
        case .sortAscending: table.sortingRows(byColumn: cell.column, ascending: true)
        case .sortDescending: table.sortingRows(byColumn: cell.column, ascending: false)
        case .alignLeft, .alignCenter, .alignRight: table.aligningColumn(cell.column, alignment ?? .none)
        }
    }

    /// Where the cell being edited goes once the action is done: into a new row or column, or along with the row
    /// or column that moved.
    func destination(from cell: MarkdownTable.Position, rows: Int, columns: Int) -> MarkdownTable.Position {
        switch self {
        case .addRowBelow, .moveRowDown: .init(row: cell.row + 1, column: cell.column)
        case .moveRowUp: .init(row: cell.row - 1, column: cell.column)
        case .deleteRow: .init(row: min(cell.row, rows - 2), column: cell.column)
        case .addColumnAfter, .moveColumnRight: .init(row: cell.row, column: cell.column + 1)
        case .moveColumnLeft: .init(row: cell.row, column: cell.column - 1)
        case .deleteColumn: .init(row: cell.row, column: min(cell.column, columns - 2))
        case .addRowAbove, .addColumnBefore, .sortAscending, .sortDescending, .alignLeft, .alignCenter, .alignRight: cell
        }
    }
}

/// The table cell the caret is in, in the table's Markdown.
struct TableCaret: Equatable {
    let widgetID: Int
    let cell: MarkdownTable.Position
}

/// The table cell being edited in the editor, for Format › Table.
struct TableCellSelection: Equatable {
    let cell: MarkdownTable.Position
    let rows: Int
    let columns: Int
    let alignment: MarkdownTable.Alignment
    let perform: (TableAction) -> Void

    func isEnabled(_ action: TableAction) -> Bool {
        action.isEnabled(at: cell, rows: rows, columns: columns)
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.cell == rhs.cell && lhs.rows == rhs.rows && lhs.columns == rhs.columns && lhs.alignment == rhs.alignment
    }
}

// MARK: - Widget

/// A table in the editor, drawn as a grid like reading view's, with a field over the cell being edited. A click on
/// a cell edits its Markdown in place, and a click on a link in a cell follows it, as in the text around the table.
/// Tab and Shift-Tab go to the next and previous cell, and Return to the cell below, with its text selected. Tab past
/// the last cell, or Return in the last row, adds a row, as in Obsidian. Esc goes back to the text. A cell's change
/// goes into the note when the field moves on or closes, as one step for Edit › Undo.
///
/// As in Obsidian, a column is never narrower than its longest word, so a table too wide for the page scrolls
/// sideways inside the widget, which stays as wide as the page. The grid and the field sit in a scroll view that
/// moves only sideways, and a scroll up or down goes on to the note.
final class TableWidgetContent: NSView, EditorWidgetContent, NSTextFieldDelegate {
    var sizeDidChange: (() -> Void)?
    var handlesClicks: Bool { true }

    /// The table, read from `source` rather than from the note, so its ranges start at 0.
    private(set) var table: MarkdownTable
    private var source: String
    private var cells: TableCells
    private weak var host: EditorWidgetHost?
    private let controller: NSHostingController<SizeReporting<TableGridView>>
    private let relay = SizeRelay()
    private let frames = TableCellFrames()
    private var maxWidth = Typography.readableWidth
    private var typography = Typography()
    private var widths: [CGFloat] = []
    private var gridSize = CGSize.zero
    private let scrollView = TableScrollView()
    /// The grid and the field at the grid's full size, which the scroll view moves. Cells' frames are in its
    /// coordinates.
    private let document = TableDocumentView()
    private var latch = ScrollAxisLatch()
    nonisolated(unsafe) private var scrollerStyleObserver: NSObjectProtocol?
    nonisolated(unsafe) private var clipObserver: NSObjectProtocol?
    let field = TableCellField()
    /// The cell the field edits.
    private(set) var editing: MarkdownTable.Position?
    /// What the field held when it last matched the note, so a cell left without typing writes nothing.
    private var shownText = ""
    /// The field takes the keyboard once its cell is on screen.
    private var needsFocus = false
    /// The field's text starts selected, as after Tab, rather than with the caret at its end.
    private var selectsText = false
    /// Set while the field moves from one cell to another, which ends its editing without leaving the table.
    private var isMovingField = false
    /// The link a press landed on, which the release follows when it lands on the same link.
    private var pressedLink: URL?
    /// The height the grid keeps for the field's text in the cell being edited. The cell's Markdown can take more
    /// lines than the cell shows, so its row grows to fit, as in Obsidian, and the field stays clear of the row below.
    private var fieldRow: TableGridView.FieldRow?

    init?(source: String, host: EditorWidgetHost?) {
        guard let table = MarkdownTable.parse(source as NSString, in: NSRange(location: 0, length: (source as NSString).length)) else { return nil }
        self.table = table
        self.source = source
        self.host = host
        cells = TableCells(table, typography: typography)
        controller = NSHostingController(rootView: SizeReporting(content: TableGridView.empty, relay: relay))
        controller.sizingOptions = []
        super.init(frame: .zero)
        scrollView.drawsBackground = false
        scrollView.horizontalScroller = TableScroller()
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.verticalScrollElasticity = .none
        scrollView.documentView = document
        addSubview(scrollView)
        document.addSubview(controller.view)
        relay.action = { [weak self] in self?.gridMayHaveResized() }
        frames.onChange = { [weak self] in self?.placeField() }
        frames.onLinksChange = { [weak self] in self?.linksMayHaveMoved() }
        // A mouse plugged in or taken out changes whether the scroller takes room under the grid.
        scrollerStyleObserver = NotificationCenter.default.addObserver(
            forName: NSScroller.preferredScrollerStyleDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.sizeDidChange?()
            }
        }
        // Scrolling sideways moves the links under the pointer.
        scrollView.contentView.postsBoundsChangedNotifications = true
        clipObserver = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification, object: scrollView.contentView, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.linksMayHaveMoved()
            }
        }

        field.delegate = self
        field.isHidden = true
        document.addSubview(field)
        render()
    }

    deinit {
        scrollerStyleObserver.map(NotificationCenter.default.removeObserver)
        clipObserver.map(NotificationCenter.default.removeObserver)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool { true }

    // MARK: Content

    /// The table's text after an edit. The view stays, so the field keeps the keyboard.
    func update(source: String) {
        guard source != self.source,
              let table = MarkdownTable.parse(source as NSString, in: NSRange(location: 0, length: (source as NSString).length)) else { return }
        self.source = source
        self.table = table
        cells = TableCells(table, typography: typography)
        frames.keep(rows: table.rowCount, columns: table.columnCount)
        if let cell = editing, cell.row >= table.rowCount || cell.column >= table.columnCount {
            // The cell went, as after Undo took back a new row.
            editing = nil
            DispatchQueue.main.async { [weak self] in self?.host?.focusText() }
            endEditing()
        }
        render()
    }

    /// Undo, a reload or another edit changed the table under the field, so the cell it edits may now be another
    /// one. The field closes without writing what it holds, which would land in that other cell.
    func textDidChangeElsewhere() {
        guard editing != nil else { return }
        editing = nil
        // Not during the restyle, which runs inside the text storage's editing.
        DispatchQueue.main.async { [weak self] in self?.host?.focusText() }
        endEditing()
    }

    /// VoiceOver's press edits the first header cell.
    func activate() -> Bool {
        edit(.init(row: 0, column: 0))
        return true
    }

    /// Text typed in the cell that the note doesn't have yet.
    var hasUncommittedText: Bool {
        editing != nil && field.stringValue != shownText
    }

    /// A file in the vault changed, which can light up or dim a link in a cell, or change an image in one.
    func reload() {
        render()
    }

    func setTypography(_ typography: Typography) {
        guard typography != self.typography else { return }
        self.typography = typography
        cells = TableCells(table, typography: typography)
        (field.cell as? TableCellFieldCell)?.lineSpacing = typography.lineSpacing
        if let editing {
            field.font = cells.font(forRow: editing.row)
        }
        render()
        sizeDidChange?()
    }

    var embeds: [Embed] {
        cells.rows.flatMap { $0.flatMap { $0.compactMap { if case .embed(let embed) = $0.kind { embed } else { nil } } } }
    }

    /// No wider than `maxWidth`, even when the grid is, since the grid scrolls sideways inside.
    func preferredSize(maxWidth: CGFloat) -> CGSize {
        if maxWidth != self.maxWidth {
            self.maxWidth = maxWidth
            render()
        }
        let width = min(gridSize.width, maxWidth)
        return CGSize(width: width, height: gridSize.height + scrollerRoom(width: width))
    }

    /// The room a scroller that always shows takes under a grid wider than the widget. An overlay scroller takes
    /// none.
    private func scrollerRoom(width: CGFloat) -> CGFloat {
        guard gridSize.width > width, NSScroller.preferredScrollerStyle == .legacy else { return 0 }
        return NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy)
    }

    private var context: BlockContext {
        host?.context ?? BlockContext(resolver: LinkResolver(tree: []))
    }

    private func render() {
        widths = cells.columnWidths(fitting: maxWidth)
        fieldRow = measuredFieldRow(widths: widths)
        controller.rootView = SizeReporting(
            content: TableGridView(cells: cells, widths: widths, context: context, frames: frames, fieldRow: fieldRow),
            relay: relay,
            typography: typography
        )
        measure()
    }

    private func measuredFieldRow(widths: [CGFloat]) -> TableGridView.FieldRow? {
        guard let cell = editing, cell.column < widths.count else { return nil }
        let width = widths[cell.column] - 2 * (TableCells.horizontalPadding - TableCellFieldCell.textPadding)
        let height = field.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: .greatestFiniteMagnitude)).height ?? 0
        return .init(cell: cell, height: ceil(height))
    }

    /// Lays the grid out again when the field's text gains or loses a line, or the field moves to another cell, and
    /// tells the editor if the grid's height changed.
    private func fitRowToField() {
        guard measuredFieldRow(widths: widths) != fieldRow else { return }
        let old = gridSize
        render()
        if gridSize != old {
            sizeDidChange?()
        }
    }

    private func measure() {
        let size = controller.sizeThatFits(in: CGSize(width: widths.reduce(0, +), height: .greatestFiniteMagnitude))
        gridSize = CGSize(width: ceil(size.width), height: ceil(size.height))
        needsLayout = true
    }

    /// The grid got taller or shorter by itself, as when an image in a cell loads.
    private func gridMayHaveResized() {
        let old = gridSize
        measure()
        if gridSize != old {
            sizeDidChange?()
        }
    }

    override func layout() {
        super.layout()
        scrollView.frame = bounds
        // At the grid's own size, so its cells' frames are the document's coordinates.
        let grid = NSRect(origin: .zero, size: gridSize)
        if document.frame != grid {
            document.frame = grid
        }
        controller.view.frame = grid
        // The scroller showing or hiding changes where the cells end.
        window?.invalidateCursorRects(for: self)
        placeField()
    }

    /// Over the cells, and not over a scroller that always shows. Links get the pointing hand, as in the text. Their
    /// rects come after the cells' so they win.
    override func resetCursorRects() {
        let shown = convert(scrollView.contentView.frame, from: scrollView)
        addCursorRect(shown, cursor: .iBeam)
        for link in frames.links where link.cell != editing {
            let rect = convert(link.rect, from: document).intersection(shown)
            if !rect.isEmpty {
                addCursorRect(rect, cursor: .pointingHand)
            }
        }
    }

    private func linksMayHaveMoved() {
        window?.invalidateCursorRects(for: self)
    }

    // MARK: Clicks

    /// Clicks land on the cells, and the field and the scroller take their own.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        if let scroller = scrollView.horizontalScroller, hit.isDescendant(of: scroller) { return hit }
        if !field.isHidden, hit.isDescendant(of: field) { return hit }
        return self
    }

    /// A press on a link waits for the release. A press anywhere else in a cell edits it. As in the text, a link
    /// follows with any modifier keys down except Control, which opens the cell's menu.
    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if !event.modifierFlags.contains(.control), let link = link(at: point) {
            pressedLink = link.url
            return
        }
        guard let cell = cell(at: point) else { return }
        edit(cell)
    }

    override func mouseUp(with event: NSEvent) {
        guard let pressed = pressedLink else { return }
        pressedLink = nil
        guard link(at: convert(event.locationInWindow, from: nil))?.url == pressed else { return }
        follow(pressed)
    }

    /// Closes the cell being edited, keeping what was typed, and follows the link as a click in the text does.
    private func follow(_ url: URL) {
        if editing != nil {
            commit()
            editing = nil
            host?.focusText()
            endEditing()
        }
        host?.followLink(url, in: self)
    }

    /// The link at `point`, in this view, where the grid shows. The cell being edited shows its Markdown instead.
    func link(at point: NSPoint) -> TableCellLink? {
        let clip = scrollView.contentView
        guard clip.bounds.contains(clip.convert(point, from: self)),
              let link = frames.link(at: document.convert(point, from: self)), link.cell != editing else { return nil }
        return link
    }

    /// The links in a cell, in this view, as the grid is scrolled, in the order of the cell's text.
    func links(in cell: MarkdownTable.Position) -> [TableCellLink] {
        frames.links.filter { $0.cell == cell }.map { TableCellLink(cell: cell, rect: convert($0.rect, from: document), url: $0.url) }
    }

    /// The cell at `point`, in this view, where the grid shows.
    func cell(at point: NSPoint) -> MarkdownTable.Position? {
        let clip = scrollView.contentView
        guard clip.bounds.contains(clip.convert(point, from: self)) else { return nil }
        return frames.cell(at: document.convert(point, from: self))
    }

    /// Where a cell is in this view, as the grid is scrolled, once the grid has been laid out. Part or all of it is
    /// out of sight when the grid is scrolled away from it.
    func frame(of cell: MarkdownTable.Position) -> CGRect? {
        frames.frames[cell].map { convert($0, from: document) }
    }

    /// How far the grid is scrolled sideways, and how wide it is.
    var horizontalScroll: (offset: CGFloat, gridWidth: CGFloat) {
        (scrollView.contentView.bounds.minX, gridSize.width)
    }

    // MARK: Scrolling

    /// A scroll that's more sideways than up or down moves the grid, when it's wider than the widget, and the rest
    /// go on to the note. Scroll events over the field reach here through the scroll view.
    override func scrollWheel(with event: NSEvent) {
        let step = Self.scrollStep(of: event)
        let canScrollSideways = gridSize.width > scrollView.contentView.bounds.width + 0.5
        let sideways = latch.scrollsSideways(step, deltaX: event.scrollingDeltaX, deltaY: event.scrollingDeltaY, canScrollSideways: canScrollSideways)
        #if DEBUG
        scrollRoutes.append(sideways)
        #endif
        if sideways {
            scrollView.scrollSideways(with: event)
        } else {
            super.scrollWheel(with: event)
        }
    }

    private static func scrollStep(of event: NSEvent) -> ScrollAxisLatch.Step {
        let phase = event.phase
        let momentum = event.momentumPhase
        if phase.contains(.began) { return .gestureStart }
        if phase.contains(.mayBegin) { return .touch }
        if !phase.isDisjoint(with: [.changed, .stationary]) { return .gestureChanged }
        if !phase.isDisjoint(with: [.ended, .cancelled]) { return .gestureEnded }
        if momentum.contains(.began) { return .momentumStart }
        if !momentum.isDisjoint(with: [.changed, .stationary]) { return .momentumChanged }
        if !momentum.isEmpty { return .momentumEnded }
        return .wheel
    }

    #if DEBUG
    /// Where each scroll event went, true for the grid, for the debug driver.
    var scrollRoutes: [Bool] = []

    var horizontalScroller: NSScroller? { scrollView.horizontalScroller }
    #endif

    /// Scrolls the grid sideways and the note up or down so that `rect`, in the grid, shows.
    private func scrollToShow(_ rect: NSRect) {
        document.scrollToVisible(rect)
        scrollToVisible(convert(rect, from: document))
    }

    func contextMenu(for event: NSEvent) -> NSMenu? {
        contextMenu(at: convert(event.locationInWindow, from: nil))
    }

    func contextMenu(at point: NSPoint) -> NSMenu? {
        guard let cell = cell(at: point) else { return nil }
        if editing != nil {
            commit()
            editing = nil
            host?.focusText()
            endEditing()
        }
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.addItem(TableMenuAction.item("Edit Cell") { [weak self] in self?.edit(cell) })
        for group in TableAction.groups {
            menu.addItem(.separator())
            for action in group {
                let item = TableMenuAction.item(action.title) { [weak self] in self?.perform(action, at: cell) }
                item.isEnabled = action.isEnabled(at: cell, rows: table.rowCount, columns: table.columnCount)
                if let alignment = action.alignment, table.alignments[cell.column] == alignment {
                    item.state = .on
                }
                menu.addItem(item)
            }
        }
        menu.addItem(.separator())
        menu.addItem(TableMenuAction.item("Edit Table Markdown") { [weak self] in
            guard let self else { return }
            host?.editTableSource(self)
        })
        return menu
    }

    // MARK: Editing

    /// Puts the field over a cell, with the keyboard, and the cell's Markdown in it, selected when the keyboard
    /// moved there.
    func edit(_ cell: MarkdownTable.Position, selectingText: Bool = false) {
        commit()
        if field.currentEditor() != nil {
            // Ends the field's editing, so the next cell starts with an undo history of its own.
            isMovingField = true
            window?.makeFirstResponder(nil)
            isMovingField = false
        }
        guard cell.row < table.rowCount, cell.column < table.columnCount else {
            if editing != nil {
                editing = nil
                host?.focusText()
                endEditing()
            }
            return
        }
        editing = cell
        field.stringValue = table.text(at: cell)
        shownText = field.stringValue
        field.font = cells.font(forRow: cell.row)
        field.alignment = TableCells.textAlignment(table.alignments[cell.column])
        field.setAccessibilityLabel(cell.row == 0 ? "Header, column \(cell.column + 1)" : "Row \(cell.row), column \(cell.column + 1)")
        needsFocus = true
        selectsText = selectingText
        fitRowToField()
        placeField()
        publishSelection()
        linksMayHaveMoved()
    }

    /// Writes the field's text into the cell, if it changed. The field stays open.
    func commit() {
        guard let cell = editing, field.stringValue != shownText else { return }
        let text = field.stringValue
        if host?.editTable(self, actionName: "Edit Cell", { $0.settingText(text, at: cell) }) == true {
            shownText = text
        }
    }

    /// Takes the field away. The caller moves the keyboard first, because hiding the field would otherwise hand the
    /// keyboard to the next view in the window.
    private func endEditing() {
        editing = nil
        needsFocus = false
        field.isHidden = true
        fitRowToField()
        publishSelection()
        linksMayHaveMoved()
    }

    /// Leaves the cell for the text after the table, as Esc does.
    private func leave() {
        commit()
        editing = nil
        host?.leaveTable(self)
        endEditing()
    }

    /// Runs an action on a cell. While a cell is being edited, its text goes in first, and the field follows the
    /// cell to where the action puts it.
    func perform(_ action: TableAction, at cell: MarkdownTable.Position? = nil) {
        guard let cell = cell ?? editing else { return }
        let wasEditing = editing != nil
        commit()
        // The action can move the cell's text elsewhere, where the field's text mustn't go again.
        editing = nil
        let (rows, columns) = (table.rowCount, table.columnCount)
        host?.editTable(self, actionName: action.undoName) { action.edit($0, at: cell) }
        if wasEditing {
            edit(action.destination(from: cell, rows: rows, columns: columns))
        }
    }

    private func placeField() {
        guard let cell = editing, let frame = frames.frames[cell] else { return }
        // The field's text lines up with the cell's. Until the grid lays out the taller row, the field grows down.
        var rect = frame.insetBy(dx: TableCells.horizontalPadding - TableCellFieldCell.textPadding, dy: TableCells.verticalPadding)
        let needed = field.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: rect.width, height: .greatestFiniteMagnitude)).height ?? rect.height
        rect.size.height = max(rect.height, ceil(needed))
        let moved = field.frame != rect
        if moved {
            field.frame = rect
        }
        field.isHidden = false
        // The whole cell sideways, so the first and last columns show the grid's edge, and the field with a margin
        // up and down.
        let shown = NSRect(x: frame.minX, y: rect.minY - 8, width: frame.width, height: rect.height + 16)
        guard needsFocus, let window, !isHiddenOrHasHiddenAncestor else {
            // The grid laid out anew under the field, as when a column widened to fit the text of the cell left
            // behind, or the row grew as you typed.
            if moved, field.currentEditor() != nil {
                scrollToShow(shown)
            }
            return
        }
        needsFocus = false
        isMovingField = true
        window.makeFirstResponder(field)
        isMovingField = false
        if let editor = field.currentEditor() {
            let length = (editor.string as NSString).length
            editor.selectedRange = selectsText ? NSRange(location: 0, length: length) : NSRange(location: length, length: 0)
        }
        scrollToShow(shown)
        // The widget view that had the keyboard published an empty selection as it gave it up.
        publishSelection()
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        placeField()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        placeField()
    }

    /// The caret went into the table's text, which shows in place of the grid.
    override func viewDidHide() {
        super.viewDidHide()
        guard editing != nil else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, editing != nil, isHiddenOrHasHiddenAncestor else { return }
            commit()
            editing = nil
            host?.focusText()
            endEditing()
        }
    }

    private func publishSelection() {
        let selection = editing.map { cell in
            TableCellSelection(cell: cell, rows: table.rowCount, columns: table.columnCount, alignment: table.alignments[cell.column]) { [weak self] action in
                self?.perform(action)
            }
        }
        host?.tableCellDidChange(self, to: selection)
    }

    // MARK: Field

    func controlTextDidChange(_ notification: Notification) {
        fitRowToField()
        placeField()
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        guard !isMovingField, editing != nil else { return }
        // A click elsewhere: the cell keeps what was typed.
        commit()
        endEditing()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard let cell = editing else { return false }
        switch selector {
        case #selector(NSResponder.insertTab(_:)):
            move(.tab, from: cell)
        case #selector(NSResponder.insertBacktab(_:)):
            move(.backtab, from: cell)
        case #selector(NSResponder.insertNewline(_:)):
            move(.newline, from: cell)
        case #selector(NSResponder.cancelOperation(_:)):
            leave()
        default:
            return false
        }
        return true
    }

    private func move(_ key: MarkdownTable.CellKey, from cell: MarkdownTable.Position) {
        switch table.move(key, from: cell) {
        case .cell(let next):
            edit(next, selectingText: true)
        case .newRow(let row, let next):
            commit()
            host?.editTable(self, actionName: "Add Row") { $0.insertingRow(at: row) }
            edit(next, selectingText: true)
        case .none:
            NSSound.beep()
        }
    }
}

/// Scrolls a wide table's grid sideways. Scroll events that reach it from the field go to the table's view, which
/// sends back the ones that move the grid and hands the rest to the note.
final class TableScrollView: NSScrollView {
    override func scrollWheel(with event: NSEvent) {
        nextResponder?.scrollWheel(with: event)
    }

    func scrollSideways(with event: NSEvent) {
        super.scrollWheel(with: event)
    }
}

/// The grid's scroller. Resizing alone doesn't draw a scroller again, so one first drawn while the widget was still
/// narrow would keep looking like an upright one.
final class TableScroller: NSScroller {
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsDisplay = true
    }
}

/// Holds the grid and the cell's field, from the grid's top left.
final class TableDocumentView: NSView {
    override var isFlipped: Bool { true }
}

/// A cell's field: plain text that wraps, on the text's background, with a focus ring.
final class TableCellField: NSTextField {
    override class var cellClass: AnyClass? {
        get { TableCellFieldCell.self }
        set {}
    }

    init() {
        super.init(frame: .zero)
        isBordered = false
        isBezeled = false
        drawsBackground = true
        backgroundColor = .textBackgroundColor
        focusRingType = .exterior
        usesSingleLineMode = false
        lineBreakMode = .byWordWrapping
        cell?.wraps = true
        cell?.isScrollable = false
        maximumNumberOfLines = 0
        allowsEditingTextAttributes = false
        toolTip = "Tab moves to the next cell and Return to the cell below, adding a row at the end. Esc goes back to the text."
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Text typed into an emptied field arrives without the line spacing, so each change puts it back.
    override func textDidChange(_ notification: Notification) {
        if let editor = currentEditor() {
            (cell as? TableCellFieldCell)?.spaceLines(in: editor)
        }
        super.textDidChange(notification)
    }
}

/// Edits with the grid's line spacing, in a field editor of its own, since the window's shared one would keep the
/// spacing for every other field.
final class TableCellFieldCell: NSTextFieldCell {
    /// Between the field's edge and its text, as the field editor lays it out.
    static let textPadding: CGFloat = 2
    /// The grid's, at the vault's font size.
    var lineSpacing = Typography().lineSpacing

    private let editor: NSTextView = {
        // The grid's Text lays out lines as string drawing does: 19 pt tall for 15 pt text, where TextKit's default
        // typesetter makes them 18. This typesetter matches the grid.
        let editor = NSTextView(usingTextLayoutManager: false)
        editor.layoutManager?.typesetterBehavior = .behavior_10_2_WithCompatibility
        editor.isFieldEditor = true
        return editor
    }()

    private var paragraphStyle: NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.alignment = alignment
        style.lineSpacing = lineSpacing
        return style
    }

    override func fieldEditor(for controlView: NSView) -> NSTextView? {
        editor
    }

    override func setUpFieldEditorAttributes(_ textObj: NSText) -> NSText {
        let text = super.setUpFieldEditorAttributes(textObj)
        // AppKit pads centered text 4 pt on each side instead of 2, so text that sets its column's width would wrap.
        (text as? NSTextView)?.textContainer?.lineFragmentPadding = Self.textPadding
        return text
    }

    override func select(withFrame rect: NSRect, in controlView: NSView, editor textObj: NSText, delegate: Any?, start selStart: Int, length selLength: Int) {
        super.select(withFrame: rect, in: controlView, editor: textObj, delegate: delegate, start: selStart, length: selLength)
        spaceLines(in: textObj)
    }

    override func edit(withFrame rect: NSRect, in controlView: NSView, editor textObj: NSText, delegate: Any?, event: NSEvent?) {
        super.edit(withFrame: rect, in: controlView, editor: textObj, delegate: delegate, event: event)
        spaceLines(in: textObj)
    }

    /// Gives the field editor's text the grid's line spacing.
    func spaceLines(in text: NSText) {
        guard let view = text as? NSTextView, let storage = view.textStorage else { return }
        let style = paragraphStyle
        view.defaultParagraphStyle = style
        view.typingAttributes[.paragraphStyle] = style
        storage.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: storage.length))
    }

    /// The height comes from the text as the field editor lays it out. AppKit's own measure pads centered text 4 pt
    /// on each side, so it wraps text that the editor fits on one line.
    override func cellSize(forBounds rect: NSRect) -> NSSize {
        let size = super.cellSize(forBounds: rect)
        guard let font else { return size }
        let text = NSAttributedString(string: stringValue.isEmpty ? " " : stringValue, attributes: [.font: font, .paragraphStyle: paragraphStyle])
        let width = rect.width - 2 * Self.textPadding
        let height = text.boundingRect(with: NSSize(width: width, height: .greatestFiniteMagnitude), options: .usesLineFragmentOrigin).height
        return NSSize(width: size.width, height: ceil(height))
    }
}

/// Runs a menu item's closure. The item holds it as its represented object, since it keeps its target weakly.
final class TableMenuAction: NSObject {
    private let handler: () -> Void

    private init(_ handler: @escaping () -> Void) {
        self.handler = handler
    }

    static func item(_ title: String, handler: @escaping () -> Void) -> NSMenuItem {
        let action = TableMenuAction(handler)
        let item = NSMenuItem(title: title, action: #selector(run), keyEquivalent: "")
        item.target = action
        item.representedObject = action
        return item
    }

    @objc private func run() {
        handler()
    }
}

// MARK: - Grid

/// One line of a link's text in a cell, in the grid. A link that wraps has one for each line.
struct TableCellLink: Equatable {
    let cell: MarkdownTable.Position
    let rect: CGRect
    let url: URL
}

/// Where each cell and the links in it are in the grid, as SwiftUI lays them out, for clicks and the field.
final class TableCellFrames {
    private(set) var frames: [MarkdownTable.Position: CGRect] = [:]
    private var linksByCell: [MarkdownTable.Position: [TableCellLink]] = [:]
    var onChange: (() -> Void)?
    var onLinksChange: (() -> Void)?

    func set(_ frame: CGRect, for cell: MarkdownTable.Position) {
        guard frames[cell] != frame else { return }
        frames[cell] = frame
        onChange?()
    }

    func setLinks(_ links: [TableCellLink], for cell: MarkdownTable.Position) {
        guard linksByCell[cell, default: []] != links else { return }
        linksByCell[cell] = links
        onLinksChange?()
    }

    var links: [TableCellLink] {
        linksByCell.values.flatMap(\.self)
    }

    func cell(at point: CGPoint) -> MarkdownTable.Position? {
        frames.first { $0.value.contains(point) }?.key
    }

    func link(at point: CGPoint) -> TableCellLink? {
        links.first { $0.rect.contains(point) }
    }

    /// Forgets the cells a smaller table no longer has.
    func keep(rows: Int, columns: Int) {
        frames = frames.filter { $0.key.row < rows && $0.key.column < columns }
        linksByCell = linksByCell.filter { $0.key.row < rows && $0.key.column < columns }
    }
}

/// What the grid shows: each cell's Markdown read as reading view reads it, and how wide each column can be.
struct TableCells {
    static let horizontalPadding: CGFloat = 12
    static let verticalPadding: CGFloat = 7

    let alignments: [MarkdownTable.Alignment]
    /// The header first.
    let rows: [[[InlineRun]]]
    private let typography: Typography
    /// The narrowest each column can get without breaking a word, and its width with no line wrapping.
    private let narrowest: [CGFloat]
    private let widest: [CGFloat]

    init(_ table: MarkdownTable, typography: Typography) {
        self.typography = typography
        alignments = table.alignments
        let columns = table.columnCount
        // Inline footnotes are reading view's alone, so a cell shows `^[…]` as written.
        let parsed: TableBlock? = ReadingModel.blocks(for: table.markdown, readsFootnotes: false).lazy.compactMap { block in
            switch block {
            case .table(let found): found
            case .anchored(_, .table(let found)): found
            default: nil
            }
        }.first
        rows = (0..<table.rowCount).map { row in
            (0..<columns).map { column in
                let read = row == 0 ? parsed?.header : parsed.flatMap { $0.rows.indices.contains(row - 1) ? $0.rows[row - 1] : nil }
                if let read, read.indices.contains(column) { return read[column] }
                let text = table.text(at: .init(row: row, column: column))
                return text.isEmpty ? [] : [InlineRun(text: text)]
            }
        }
        var narrowest = Array(repeating: CGFloat(44), count: columns)
        var widest = narrowest
        for (index, row) in rows.enumerated() {
            for (column, runs) in row.enumerated() {
                // The grid draws code at the size of the text around it.
                let codeFont = NSFont.monospacedSystemFont(ofSize: typography.bodySize, weight: .regular)
                let measured = Self.measure(runs, font: Self.font(forRow: index, typography: typography), codeFont: codeFont)
                narrowest[column] = max(narrowest[column], measured.word + 2 * Self.horizontalPadding)
                widest[column] = max(widest[column], measured.line + 2 * Self.horizontalPadding)
            }
        }
        self.narrowest = narrowest
        self.widest = widest.indices.map { max(widest[$0], narrowest[$0]) }
    }

    /// Column widths for `maxWidth`, the way a browser lays out a table: none narrower than its longest word, so the
    /// grid can be wider than `maxWidth`.
    func columnWidths(fitting maxWidth: CGFloat) -> [CGFloat] {
        TableLayout.columnWidths(narrowest: narrowest, widest: widest, fitting: maxWidth)
    }

    /// The header's is semibold.
    func font(forRow row: Int) -> NSFont {
        Self.font(forRow: row, typography: typography)
    }

    private static func font(forRow row: Int, typography: Typography) -> NSFont {
        .systemFont(ofSize: typography.bodySize, weight: row == 0 ? .semibold : .regular)
    }

    /// How wide the runs are on one line, and the widest piece of them that a line can't break. Images count at the
    /// size their link asks for, and lines can break around them. An image shrinks to fit a narrow column, as in
    /// Obsidian, so it never counts as that piece.
    private static func measure(_ runs: [InlineRun], font: NSFont, codeFont: NSFont) -> (line: CGFloat, word: CGFloat) {
        var widestLine: CGFloat = 0
        var line: CGFloat = 0
        var word: CGFloat = 0
        // The text between line breaks and images, as one string, since a word can span runs, as in `re**lendo**`.
        var stretch = ""
        var parts: [(range: NSRange, attributes: [NSAttributedString.Key: Any])] = []
        func endStretch() {
            let text = stretch as NSString
            // A little extra for each run, for italics and the code's background, which SwiftUI draws a bit wider.
            func width(of range: NSRange) -> CGFloat {
                parts.reduce(0) { total, part in
                    let overlap = NSIntersectionRange(part.range, range)
                    guard overlap.length > 0 else { return total }
                    return total + (text.substring(with: overlap) as NSString).size(withAttributes: part.attributes).width + 2
                }
            }
            line += width(of: NSRange(location: 0, length: text.length))
            for piece in TableLayout.unbreakablePieces(of: stretch) {
                word = max(word, width(of: piece))
            }
            stretch = ""
            parts = []
        }
        for run in runs {
            switch run.kind {
            case .lineBreak:
                endStretch()
                widestLine = max(widestLine, line)
                line = 0
            case .embed(let embed) where embed.kind == .image:
                endStretch()
                line += CGFloat(embed.size?.width ?? 120)
            default:
                var runFont = run.kind == .code ? codeFont : font
                if run.style.contains(.bold) {
                    runFont = NSFontManager.shared.convert(runFont, toHaveTrait: .boldFontMask)
                }
                let start = (stretch as NSString).length
                stretch += run.text
                parts.append((NSRange(location: start, length: (stretch as NSString).length - start), [.font: runFont]))
            }
        }
        endStretch()
        return (max(widestLine, line), word)
    }

    static func textAlignment(_ alignment: MarkdownTable.Alignment) -> NSTextAlignment {
        switch alignment {
        case .center: .center
        case .right: .right
        case .left, .none: .natural
        }
    }
}

/// The grid, like reading view's table: a shaded header, a line between rows and a rounded border, with each
/// column's alignment and the cells' Markdown shown as reading view shows it.
struct TableGridView: View {
    /// The cell being edited and the height of the field's text in it.
    struct FieldRow: Equatable {
        let cell: MarkdownTable.Position
        let height: CGFloat
    }

    let cells: TableCells?
    let widths: [CGFloat]
    let context: BlockContext
    let frames: TableCellFrames?
    @Environment(\.typography) private var typography
    var fieldRow: FieldRow?

    static let empty = TableGridView(cells: nil, widths: [], context: BlockContext(resolver: LinkResolver(tree: [])), frames: nil)
    private nonisolated static let space = "table"

    var body: some View {
        if let cells {
            Grid(alignment: .topLeading, horizontalSpacing: 0, verticalSpacing: 0) {
                GridRow {
                    ForEach(Array(cells.rows[0].enumerated()), id: \.offset) { column, runs in
                        cell(runs, row: 0, column: column)
                            .fontWeight(.semibold)
                            .background(.quaternary.opacity(0.5))
                    }
                }
                ForEach(Array(cells.rows.enumerated().dropFirst()), id: \.offset) { row, runs in
                    Divider()
                    GridRow {
                        ForEach(Array(runs.enumerated()), id: \.offset) { column, runs in
                            cell(runs, row: row, column: column)
                        }
                    }
                }
            }
            // Without it, the row dividers stretch the grid to all the width it's offered.
            .frame(width: widths.reduce(0, +))
            .coordinateSpace(.named(Self.space))
            .font(.system(size: typography.bodySize))
            .clipShape(.rect(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.separator))
        }
    }

    private func cell(_ runs: [InlineRun], row: Int, column: Int) -> some View {
        let width = column < widths.count ? widths[column] : 80
        let alignment = cells?.alignments[column] ?? .none
        let fieldHeight = fieldRow.flatMap { $0.cell == .init(row: row, column: column) ? $0.height : nil } ?? 0
        let position = MarkdownTable.Position(row: row, column: column)
        return InlineText(runs: runs, context: context)
            .environment(\.marksInlineLinks, true)
            // Every cell reports its links, even when it has none, so a cell whose link was edited away stops
            // following it.
            .backgroundPreferenceValue(Text.LayoutKey.self) { layouts in
                GeometryReader { proxy in
                    let links = Self.links(in: layouts, proxy: proxy, cell: position)
                    Color.clear
                        .onChange(of: links, initial: true) { frames?.setLinks(links, for: position) }
                }
            }
            .environment(\.inlineImageWidthLimit, max(width - 2 * TableCells.horizontalPadding, 16))
            .multilineTextAlignment(textAlignment(alignment))
            .frame(minHeight: max(ceil(typography.bodySize * 1.2), fieldHeight), alignment: .top)
            .padding(.horizontal, TableCells.horizontalPadding)
            .padding(.vertical, TableCells.verticalPadding)
            .frame(width: width, alignment: frameAlignment(alignment))
            .frame(maxHeight: .infinity, alignment: .top)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { frame in
                frames?.set(frame, for: position)
            }
    }

    /// Where the cell's marked links are in the grid, from the layout of its text.
    private static func links(in layouts: Text.LayoutKey.Value, proxy: GeometryProxy, cell: MarkdownTable.Position) -> [TableCellLink] {
        let offset = proxy.frame(in: .named(space)).origin
        var links: [TableCellLink] = []
        for anchored in layouts {
            let origin = proxy[anchored.origin]
            for line in anchored.layout {
                for run in line {
                    guard let marker = run[InlineLinkMarker.self] else { continue }
                    let rect = run.typographicBounds.rect.offsetBy(dx: origin.x + offset.x, dy: origin.y + offset.y)
                    links.append(TableCellLink(cell: cell, rect: rect, url: marker.url))
                }
            }
        }
        return links
    }

    private func textAlignment(_ alignment: MarkdownTable.Alignment) -> TextAlignment {
        switch alignment {
        case .center: .center
        case .right: .trailing
        case .left, .none: .leading
        }
    }

    private func frameAlignment(_ alignment: MarkdownTable.Alignment) -> Alignment {
        switch alignment {
        case .center: .top
        case .right: .topTrailing
        case .left, .none: .topLeading
        }
    }
}

// MARK: - Host

extension EditorWidgetHost {
    /// Every table shares one identity, so a restyle hands each table's view back to it, in the order of the text,
    /// with its new text, and the cell being edited keeps the keyboard.
    private struct TableIdentity: Hashable {}

    /// A table shows as a grid over its lines. Return or Edit Table Markdown shows its text. In a callout, the grid
    /// lines up with the callout's text, or with the list item that holds it, and keeps clear of the box's right side.
    func plan(for span: LivePreview.TableSpan, in storage: NSTextStorage, listItems: [LivePreview.Block]) -> EmbedWidgetPlan {
        let text = storage.mutableString
        let source = NSMaxRange(span.range) <= text.length ? text.substring(with: span.range) : ""
        let table = MarkdownTable.parse(source as NSString, in: NSRange(location: 0, length: (source as NSString).length))
        let paragraph = span.range.location < storage.length
            ? storage.attribute(.paragraphStyle, at: span.range.location, effectiveRange: nil) as? NSParagraphStyle
            : nil
        return EmbedWidgetPlan(
            identity: TableIdentity(),
            placement: .block,
            indent: indent(at: span.range.location, listDepth: span.listDepth, in: storage, listItems: listItems),
            trailing: max(-(paragraph?.tailIndent ?? 0), 0),
            label: table.map { "Table, \($0.columnCount) columns, \($0.rowCount) rows" } ?? "Table",
            help: "Click a cell to edit it, or choose Format › Table › Edit Cell. A click on a link in a cell follows it. A cell's context menu adds, moves, sorts and aligns rows and columns.",
            isImage: false,
            open: nil,
            menu: [WidgetMenuItem("Edit Table Markdown", action: nil)],
            makeContent: { [weak self] in
                if let content = TableWidgetContent(source: source, host: self) { return content }
                return EmbedChipWidget(symbol: "tablecells", title: "Table", placement: .block)
            },
            update: { ($0 as? TableWidgetContent)?.update(source: source) }
        )
    }

    /// The widget that shows `content`, and its table.
    func tableWidget(_ content: TableWidgetContent) -> (id: Int, span: LivePreview.TableSpan)? {
        guard let widget = widgets.first(where: { $0.view.content === content }), case .table(let span) = widget.span else { return nil }
        return (widget.id, span)
    }

    /// Makes the change `makeEdit` gives for the table as the note has it now, as one step for Edit › Undo. A caret
    /// after the table moves with the text, so it stays out of the table and the grid keeps showing.
    @discardableResult
    func editTable(_ content: TableWidgetContent, actionName: String, _ makeEdit: (MarkdownTable) -> TextEdit?) -> Bool {
        guard pendingEdit() == nil, let textView, let storage = textView.textStorage, let span = tableWidget(content)?.span,
              let table = span.table(in: storage.mutableString), let edit = makeEdit(table) else { return false }
        var selection = textView.selectedRange()
        if selection.location >= NSMaxRange(span.range) {
            selection.location += (edit.replacement as NSString).length - edit.range.length
        }
        isApplyingWidgetEdit = true
        defer { isApplyingWidgetEdit = false }
        return replaceText(edit, selection: selection, actionName: actionName)
    }

    /// Replaces text as one step for Edit › Undo. The selection is set before the restyle that the change runs, so
    /// the restyle shows a table the selection is out of as a grid.
    func replaceText(_ edit: TextEdit, selection: NSRange, actionName: String) -> Bool {
        guard let textView, let storage = textView.textStorage, !textView.hasMarkedText(),
              NSMaxRange(edit.range) <= storage.length else { return false }
        textView.breakUndoCoalescing()
        guard textView.shouldChangeText(in: edit.range, replacementString: edit.replacement) else { return false }
        storage.replaceCharacters(in: edit.range, with: edit.replacement)
        textView.setSelectedRange(NSRange(location: min(selection.location, storage.length), length: 0))
        textView.didChangeText()
        textView.undoManager?.setActionName(actionName)
        textView.breakUndoCoalescing()
        return true
    }

    /// Esc in a cell: the caret goes under the table, or above it at the end of the note.
    func leaveTable(_ content: TableWidgetContent) {
        guard let id = tableWidget(content)?.id else {
            focusText()
            return
        }
        deselect(id)
    }

    /// A click on a link in a cell, which goes where a click on the same link in the text would.
    func followLink(_ url: URL, in content: TableWidgetContent) {
        guard let textView, let span = tableWidget(content)?.span else { return }
        textView.clicked(onLink: url, at: span.range.location)
    }

    func editTableSource(_ content: TableWidgetContent) {
        guard let id = tableWidget(content)?.id else { return }
        editSource(of: id)
    }

    /// Text typed at `location` with the line breaks that keep it out of the table right above it, if one is.
    func tableSeparation(typing typed: String, at location: Int, insertsTyped: Bool) -> TextEdit? {
        guard pendingEdit() == nil, let text = textView?.string as NSString? else { return nil }
        for widget in widgets {
            if case .table(let span) = widget.span,
               let edit = span.separatedTyping(typed, at: location, in: text, insertsTyped: insertsTyped) {
                return edit
            }
        }
        return nil
    }

    /// The tables drawn as grids. None while an edit waits to be laid out, since their places may be out of date.
    var drawnTables: [LivePreview.TableSpan] {
        guard pendingEdit() == nil else { return [] }
        return widgets.compactMap { widget in
            if case .table(let span) = widget.span { span } else { nil }
        }
    }

    /// Whether a cell being edited holds text the note doesn't have yet.
    var hasUncommittedTableText: Bool {
        widgets.contains { ($0.view.content as? TableWidgetContent)?.hasUncommittedText == true }
    }

    /// Writes what the cells being edited hold into the note, as before a save. The cells stay open.
    func commitTableCells() {
        for widget in widgets {
            (widget.view.content as? TableWidgetContent)?.commit()
        }
    }

    /// The caret moved in the text. In a table's Markdown, Format › Table › Edit Cell edits the cell it's in, in the
    /// grid, so the keyboard alone reaches the cells.
    func caretDidMove(to selection: NSRange) {
        guard let textView, textView.window?.firstResponder === textView, pendingEdit() == nil else { return }
        let text = textView.string as NSString
        let caret = selection.length == 0 ? widgets.lazy.compactMap { widget -> TableCaret? in
            guard case .table(let span) = widget.span, Self.isInTable(selection.location, span, text: text),
                  let cell = span.table(in: text)?.position(at: selection.location) else { return nil }
            return TableCaret(widgetID: widget.id, cell: cell)
        }.first : nil
        guard caret != tableCaret else { return }
        tableCaret = caret
        let selected = caret.map { caret in
            var selected = SelectedEmbed(host: ObjectIdentifier(self), widgetID: caret.widgetID, editLink: {})
            selected.isWidgetSelected = false
            selected.editCell = { [weak self] in self?.editCellAtCaret() }
            return selected
        }
        DispatchQueue.main.async { [weak self] in
            self?.onSelectionChange(selected)
        }
    }

    /// Whether the caret at `location` shows the table's Markdown: on its lines, or at the very end of a table that
    /// ends the note.
    private static func isInTable(_ location: Int, _ span: LivePreview.TableSpan, text: NSString) -> Bool {
        let end = NSMaxRange(span.range)
        if NSLocationInRange(location, span.range) { return true }
        return location == end && end == text.length && end > 0 && !CharacterSet.newlines.contains(UnicodeScalar(text.character(at: end - 1)) ?? " ")
    }

    /// Format › Table › Edit Cell with the caret in a table's Markdown. The menu keeps a value equal to the last one
    /// while the caret moves between cells of the table, so the cell is looked up as the item runs.
    func editCellAtCaret() {
        guard let caret = tableCaret else { return }
        editCell(caret.cell, ofTable: caret.widgetID)
    }

    /// Moves the caret out of the table's lines, so the grid shows, and edits `cell` there.
    func editCell(_ cell: MarkdownTable.Position, ofTable id: Int) {
        guard let textView, let content = widget(id)?.view.content as? TableWidgetContent else { return }
        deselect(id)
        // A table alone in the note has no text around it for the caret.
        if let span = tableWidget(content)?.span, Self.isInTable(textView.selectedRange().location, span, text: textView.string as NSString) {
            NSSound.beep()
            return
        }
        content.edit(cell)
    }

    /// Gives the keyboard to the text, with the caret where it was.
    func focusText() {
        guard let textView else { return }
        textView.window?.makeFirstResponder(textView)
    }

    /// Tells the Edit and Format menus about the cell being edited, or that none is. Waits a turn, as
    /// `selectionDidChange` does.
    func tableCellDidChange(_ content: TableWidgetContent, to cell: TableCellSelection?) {
        tableCaret = nil
        let selected = cell.flatMap { cell in
            tableWidget(content).map { id, _ in
                SelectedEmbed(host: ObjectIdentifier(self), widgetID: id, editTitle: "Edit Table Markdown", editLink: { [weak self] in
                    self?.editSource(of: id)
                }, table: cell)
            }
        }
        DispatchQueue.main.async { [weak self] in
            self?.onSelectionChange(selected)
        }
    }
}
