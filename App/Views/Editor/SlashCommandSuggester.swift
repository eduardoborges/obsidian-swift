import AppKit
import SwiftUI
import VaultKit

/// The `/` menu of the note editors, visual and source alike, as Notion's: a `/` typed at the start of a line or after
/// a space lists blocks the line can turn into and things to insert, narrowed by what's typed after it. The editor
/// keeps the keyboard. Up and Down move through the rows, Return or Tab picks one, and Escape closes the list and keeps
/// what was typed. A pick takes out the `/` and what follows it and changes the line, as one step for Undo. The rules
/// are `SlashMenu`'s.
@MainActor
final class SlashCommandSuggester {
    private weak var textView: NSTextView?
    weak var vault: VaultModel?
    private let list = SuggestionListModel()
    private lazy var panel = SuggestionPanel(model: list)
    /// Where the `/` that opened the menu is. Nil while the menu is closed.
    private(set) var slash: Int?
    private var matches: [SlashCommandMatch] = []
    /// The query the rows on show were found for, so a new query selects its first row again.
    private var shownQuery: String?
    /// A `/` whose menu Escape closed, or that nothing matched. Typing after it doesn't open the menu again until the
    /// caret leaves it.
    private var dismissed: Int?
    /// Set while a pick changes the text, so the edit doesn't open the menu again.
    private var isPicking = false
    private var observers: [NSObjectProtocol] = []
    private var announcement: Task<Void, Never>?

    init() {
        list.maxVisibleRows = 8
        list.onPick = { [weak self] index in self?.pick(index) }
    }

    func attach(_ textView: NSTextView) {
        self.textView = textView
    }

    var isOpen: Bool {
        slash != nil
    }

    // MARK: Following the text

    /// After an edit: a `/` just typed opens the menu, and what's typed after it narrows the list.
    func textDidChange(isInCode: (Int) -> Bool) {
        guard !isPicking, let textView, !textView.hasMarkedText() else { return }
        let selection = textView.selectedRange()
        forgetDismissed(caret: selection.location)
        if slash == nil {
            let isUndoing = textView.undoManager.map { $0.isUndoing || $0.isRedoing } ?? false
            let typed = selection.location - 1
            guard selection.length == 0, !isUndoing, typed >= 0, typed != dismissed,
                  SlashMenu.opens(at: typed, in: textView.string, isInCode: isInCode) else { return }
            slash = typed
        }
        update()
    }

    /// After the caret moved: the list closes once the caret leaves what's typed after the `/`.
    func selectionDidChange() {
        guard !isPicking, let textView, !textView.hasMarkedText() else { return }
        forgetDismissed(caret: textView.selectedRange().location)
        if slash != nil {
            update()
        }
    }

    private func forgetDismissed(caret: Int) {
        guard let dismissed, let textView, SlashMenu.query(in: textView.string, slash: dismissed, caret: caret) == nil else { return }
        self.dismissed = nil
    }

    private func update() {
        guard let slash, let textView, textView.selectedRange().length == 0,
              let query = SlashMenu.query(in: textView.string, slash: slash, caret: textView.selectedRange().location) else {
            close()
            return
        }
        let found = SlashMenu.matches(query, in: commands)
        if found.isEmpty, SlashMenu.closesWithoutMatches(query) {
            dismiss()
            return
        }
        let selected = query == shownQuery ? list.selection.flatMap { matches.indices.contains($0) ? matches[$0].command : nil } : nil
        matches = found
        shownQuery = query
        list.rows = found.enumerated().map { row(for: $1, at: $0) }
        list.selection = found.isEmpty ? nil : selected.flatMap { command in found.firstIndex { $0.command == command } } ?? 0
        list.message = "No match found"
        show()
    }

    /// What the menu lists here. Insert template needs a note in the editor, so a canvas card goes without it.
    private var commands: [SlashCommand] {
        SlashCommand.available(templates: vault?.templatesAreOn ?? false, insertsTemplates: vault?.canInsertInNote ?? false)
    }

    // MARK: Showing the list

    private func show() {
        guard let textView, let window = textView.window, let rect = anchor() else {
            close()
            return
        }
        let wasShowing = panel.isVisible
        panel.show(below: rect, attachedTo: window)
        startObserving(window, clipView: textView.enclosingScrollView?.contentView)
        announceRows(waiting: wasShowing)
    }

    /// The `/` on screen, or nil while it's scrolled out of view.
    private func anchor() -> NSRect? {
        guard let slash, let textView, let window = textView.window else { return nil }
        // `firstRect` is in screen coordinates either way, and asking the layout manager would drop a TextKit 2 view
        // to TextKit 1.
        let rect = textView.firstRect(forCharacterRange: NSRange(location: slash, length: 0), actualRange: nil)
        let visible = window.convertToScreen(textView.convert(textView.visibleRect, to: nil))
        return visible.intersects(rect.insetBy(dx: 0, dy: -1)) ? rect : nil
    }

    private func startObserving(_ window: NSWindow, clipView: NSClipView?) {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        for name in [NSWindow.didResignKeyNotification, NSWindow.didResizeNotification] {
            observers.append(center.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.close() }
            })
        }
        if let clipView {
            clipView.postsBoundsChangedNotifications = true
            observers.append(center.addObserver(forName: NSView.boundsDidChangeNotification, object: clipView, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.reposition() }
            })
        }
    }

    /// Moves the list along with the text when it scrolls, and closes it once the `/` is out of view.
    private func reposition() {
        guard panel.isVisible, let window = panel.parent else { return }
        guard let rect = anchor() else {
            close()
            return
        }
        panel.show(below: rect, attachedTo: window)
    }

    /// Closes the menu. The text stays as typed.
    func close() {
        slash = nil
        matches = []
        shownQuery = nil
        panel.hide()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        announcement?.cancel()
        announcement = nil
    }

    /// Closes the menu and keeps it closed while the caret stays after this `/`.
    private func dismiss() {
        dismissed = slash
        close()
    }

    // MARK: Keys

    /// Up, Down, Return, Tab and Escape while the list shows. Returns false for anything else, which the editor
    /// handles as usual.
    func handle(_ selector: Selector) -> Bool {
        guard slash != nil, panel.isVisible, let key = LinkSuggestionList.Key(selector) else { return false }
        // With nothing found, Return and Tab go to the editor.
        if matches.isEmpty, key.actsOnRows {
            dismiss()
            return false
        }
        switch key {
        case .up: moveSelection(by: -1)
        case .down: moveSelection(by: 1)
        case .return, .tab: pick(list.selection ?? 0)
        case .escape: dismiss()
        }
        return true
    }

    /// Wraps around at either end.
    private func moveSelection(by offset: Int) {
        guard !matches.isEmpty else { return }
        let next = ((list.selection ?? 0) + offset + matches.count) % matches.count
        list.selection = next
        announcement?.cancel()
        announce(matches[next].command.title)
    }

    // MARK: Picking

    /// Makes the change the row at `index` stands for, in place of the `/` and what follows it.
    func pick(_ index: Int) {
        guard let slash, let textView = textView as? MarkdownTextView, matches.indices.contains(index), !textView.hasMarkedText(),
              textView.selectedRange().location > slash else {
            NSSound.beep()
            return
        }
        let command = matches[index].command
        let typed = NSRange(location: slash, length: textView.selectedRange().location - slash)
        let edit = SlashMenu.edit(
            for: command, in: textView.string, replacing: typed, inserting: insertedText(for: command), closesBrackets: textView.pairing.brackets
        )
        let visualEditor = textView.delegate as? VisualEditor.Coordinator
        var change = edit.change
        // The source editor puts the caret in the new table's first cell. The visual editor edits that cell in its
        // grid instead, which needs the caret under the table.
        if let table = edit.table, visualEditor == nil {
            change = TextChange(edits: change.edits, selection: NSRange(location: table + 2, length: 0))
        }
        close()
        isPicking = true
        apply(change, actionName: command.title, in: textView)
        isPicking = false
        if let table = edit.table {
            visualEditor?.widgets.editFirstCell(ofTableAt: table)
        }
        if command == .insertTemplate {
            vault?.isChoosingTemplate = true
        }
    }

    /// Makes `change` as one Undo step, which puts the caret back where it was. The caret moves before the editor hears
    /// of the change, so the link suggestions see the `[[` a pick writes.
    private func apply(_ change: TextChange, actionName: String, in textView: MarkdownTextView) {
        let before = textView.selectedRanges.map(\.rangeValue)
        textView.breakUndoCoalescing()
        textView.undoManager?.beginUndoGrouping()
        textView.registerSelection(before, on: .undo)
        textView.applyTyping(change)
        textView.registerSelection([change.selection], on: .redo)
        textView.undoManager?.setActionName(actionName)
        textView.undoManager?.endUndoGrouping()
        textView.breakUndoCoalescing()
        textView.scrollRangeToVisible(change.selection)
    }

    /// The date or time in the Templates settings' formats, as Insert Current Date and Time write them.
    private func insertedText(for command: SlashCommand) -> String {
        guard let vault, command == .insertCurrentDate || command == .insertCurrentTime else { return "" }
        let settings = vault.config.templates
        let variables = TemplateVariables(title: "", date: Date(), settings: settings)
        return variables.formatted(command == .insertCurrentDate ? settings.dateFormat : settings.timeFormat)
    }

    // MARK: Rows

    private func row(for match: SlashCommandMatch, at index: Int) -> SuggestionRow {
        let command = match.command
        var title = AttributedString()
        let highlights = Set(match.highlights)
        for (offset, character) in command.title.enumerated() {
            var part = AttributedString(String(character))
            if highlights.contains(offset) {
                part.inlinePresentationIntent = .stronglyEmphasized
            }
            title += part
        }
        return SuggestionRow(
            id: index, symbol: Self.symbol(for: command), title: title, detail: command.markdown, badge: nil,
            help: command.title, accessibilityLabel: command.title
        )
    }

    private static func symbol(for command: SlashCommand) -> String {
        switch command {
        case .heading1: "textformat.size.larger"
        case .heading2: "textformat.size"
        case .heading3: "textformat.size.smaller"
        case .todoList: "checklist"
        case .bulletedList: "list.bullet"
        case .numberedList: "list.number"
        case .quote: "text.quote"
        case .callout: "exclamationmark.bubble"
        case .codeBlock: "chevron.left.forwardslash.chevron.right"
        case .mathBlock: "function"
        case .table: "tablecells"
        case .divider: "minus"
        case .linkToNote: "link"
        case .embed: "photo.on.rectangle"
        case .insertTemplate: "doc.text"
        case .insertCurrentDate: "calendar"
        case .insertCurrentTime: "clock"
        }
    }

    // MARK: VoiceOver

    /// The editor keeps the keyboard, so VoiceOver wouldn't read the list on its own: it hears the count and the
    /// selected row right away when the list opens, and after a pause in typing while it filters.
    private func announceRows(waiting: Bool) {
        let selected = list.selection.flatMap { matches.indices.contains($0) ? matches[$0].command.title : nil }
        let message = matches.isEmpty ? (list.message ?? "") : "\(matches.count) commands" + (selected.map { ". \($0)" } ?? "")
        announcement?.cancel()
        guard waiting else {
            announce(message)
            return
        }
        announcement = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            self?.announce(message)
        }
    }

    private func announce(_ message: String) {
        guard !message.isEmpty else { return }
        AccessibilityNotification.Announcement(message).post()
    }
}

#if DEBUG
extension SlashCommandSuggester {
    var isUpToDate: Bool { true }

    /// Development only: does what the pointer coming over row `index` does, for `EditorDriver`.
    func debugHover(over index: Int, moved: Bool) {
        var pointer = NSEvent.mouseLocation
        if moved {
            pointer.x += 1
        }
        list.hover(over: index, pointer: pointer)
    }

    /// Development only: the menu as the panel shows it, for `EditorDriver`.
    var debugSummary: String {
        guard slash != nil else { return "closed" }
        let rows = list.rows.map { String($0.title.characters) }
        let frame = panel.frame
        return "slash(query: \((shownQuery ?? "").debugDescription)) shown=\(panel.isVisible)"
            + " selected=\(list.selection.map(String.init) ?? "none") rows=\(rows.joined(separator: " | "))"
            + " message=\(rows.isEmpty ? list.message ?? "" : "")"
            + " frame=\(Int(frame.minX)),\(Int(frame.minY)) \(Int(frame.width))x\(Int(frame.height))"
    }
}
#endif
