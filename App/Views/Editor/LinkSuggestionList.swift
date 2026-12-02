import AppKit
import SwiftUI
import VaultKit

/// The list of link or tag suggestions under the text they're for: the rows, the row the keyboard is on, Obsidian's
/// hints under them and what VoiceOver hears. The list never takes the keyboard. The note editor or property field it
/// belongs to keeps typing and passes it the keys that move through the rows.
@MainActor
final class LinkSuggestionList {
    /// The keys the list acts on while it shows.
    enum Key {
        case up, down, `return`, tab, escape

        init?(_ selector: Selector) {
            switch selector {
            case #selector(NSResponder.moveUp(_:)): self = .up
            case #selector(NSResponder.moveDown(_:)): self = .down
            case #selector(NSResponder.insertNewline(_:)): self = .return
            case #selector(NSResponder.insertTab(_:)): self = .tab
            case #selector(NSResponder.cancelOperation(_:)), #selector(NSTextView.complete(_:)): self = .escape
            default: return nil
            }
        }

        init?(_ key: KeyEquivalent) {
            switch key {
            case .upArrow: self = .up
            case .downArrow: self = .down
            case .return: self = .return
            case .tab: self = .tab
            case .escape: self = .escape
            default: return nil
            }
        }

        /// Up, Down, Return and Tab, which do nothing while the list shows only a message.
        var actsOnRows: Bool {
            self != .escape
        }
    }

    private let list = SuggestionListModel()
    private lazy var panel = SuggestionPanel(model: list)
    private(set) var suggestions: [LinkSuggestion] = []
    /// What the rows on show were found for, which lags behind what's typed while a search runs. Nil while the list
    /// is closed.
    private(set) var context: LinkCompletionContext?
    /// Tells VoiceOver about the rows once typing pauses.
    private var announcement: Task<Void, Never>?
    /// What VoiceOver was last told, so the same rows found again aren't read twice.
    private var lastAnnouncement = ""
    private var observers: [NSObjectProtocol] = []
    /// Where the list goes as the text scrolls: under this rectangle on screen, or nowhere once the text is out of view.
    private var anchor: () -> NSRect? = { nil }
    /// Runs when the list has to close: the window resigned key or resized, or the text scrolled out of view.
    var onDismiss: () -> Void = {}

    init(onPick: @escaping (Int) -> Void) {
        list.onPick = onPick
    }

    var isShowing: Bool {
        panel.isVisible
    }

    /// The row Return picks, or nil while no row is selected.
    var selection: Int? {
        list.selection
    }

    /// Shows `found` under the rectangle `anchor` gives, in `window`, and keeps it there while `clipView` scrolls.
    /// Rows found again for the same text, as once a newer catalog is ready, keep the row the keyboard is on.
    /// Otherwise the first row is selected, or none when `selectsFirstRow` is false.
    func show(
        _ found: [LinkSuggestion],
        for context: LinkCompletionContext,
        selectsFirstRow: Bool = true,
        in window: NSWindow?,
        scrollingWith clipView: NSClipView?,
        anchor: @escaping () -> NSRect?
    ) {
        let selected = self.context == context ? selectedSuggestion : nil
        suggestions = found
        self.context = context
        self.anchor = anchor
        list.rows = found.enumerated().map { row(for: $1, at: $0) }
        list.selection = selected.flatMap(found.firstIndex(of:)) ?? (selectsFirstRow ? 0 : nil)
        list.hints = hints(for: context)
        list.message = message(for: context)
        // A tag nobody uses yet isn't worth a list.
        guard !found.isEmpty || !context.isTag, let window, let rect = anchor() else {
            hide()
            return
        }
        let wasShowing = panel.isVisible
        panel.show(below: rect, attachedTo: window)
        startObserving(window, clipView: clipView)
        announceRows(waiting: wasShowing)
    }

    /// Hides the list and forgets its rows.
    func close() {
        context = nil
        suggestions = []
        hide()
    }

    /// Wraps around at either end, as Obsidian's list does. With no row selected, Down goes to the first row and Up
    /// to the last.
    func moveSelection(by offset: Int) {
        let count = list.rows.count
        guard count > 0 else { return }
        let current = list.selection ?? (offset > 0 ? -1 : count)
        let next = (current + offset + count) % count
        list.selection = next
        announcement?.cancel()
        announce(spokenLabel(suggestions[next]))
    }

    private var selectedSuggestion: LinkSuggestion? {
        list.selection.flatMap { suggestions.indices.contains($0) ? suggestions[$0] : nil }
    }

    /// Also drops a pending announcement, and lets the rows be read again when the panel next shows.
    private func hide() {
        panel.hide()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        announcement?.cancel()
        announcement = nil
        lastAnnouncement = ""
    }

    /// Tells VoiceOver how many rows there are and which one Return picks: right away when the list opens, and
    /// after a pause in typing while it filters, as Quick Open does.
    private func announceRows(waiting: Bool) {
        let message = if suggestions.isEmpty {
            list.message ?? ""
        } else if let selected = selectedSuggestion {
            "\(suggestions.count) suggestions. \(spokenLabel(selected))"
        } else {
            "\(suggestions.count) suggestions"
        }
        announcement?.cancel()
        guard message != lastAnnouncement else { return }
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

    /// Moves the list along with the text when it scrolls, and closes it once the text is out of view.
    private func reposition() {
        guard panel.isVisible, let window = panel.parent else { return }
        guard let rect = anchor() else {
            onDismiss()
            return
        }
        panel.show(below: rect, attachedTo: window)
    }

    private func startObserving(_ window: NSWindow, clipView: NSClipView?) {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.onDismiss() }
            },
            center.addObserver(forName: NSWindow.didResizeNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.onDismiss() }
            },
        ]
        if let clipView {
            clipView.postsBoundsChangedNotifications = true
            observers.append(center.addObserver(forName: NSView.boundsDidChangeNotification, object: clipView, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.reposition() }
            })
        }
    }

    // MARK: Rows

    private func row(for suggestion: LinkSuggestion, at index: Int) -> SuggestionRow {
        SuggestionRow(
            id: index,
            symbol: symbol(for: suggestion),
            title: highlighted(suggestion.title, at: suggestion.highlights),
            detail: detail(for: suggestion),
            badge: badge(for: suggestion),
            help: help(for: suggestion),
            accessibilityLabel: spokenLabel(suggestion)
        )
    }

    private func help(for suggestion: LinkSuggestion) -> String {
        switch suggestion.kind {
        case .file(let file): file.path
        case .tag: spokenLabel(suggestion)
        default: suggestion.title + (suggestion.file.map { "\n\($0.path)" } ?? "")
        }
    }

    private func symbol(for suggestion: LinkSuggestion) -> String {
        switch suggestion.kind {
        case .file(let file): file.symbolName
        case .alias: "arrow.turn.up.right"
        case .heading: "number"
        case .block: "paragraphsign"
        case .tag: "tag"
        }
    }

    private func detail(for suggestion: LinkSuggestion) -> String? {
        let isVaultWide: Bool = switch context?.kind {
        case .vaultHeading, .vaultBlock: true
        default: false
        }
        switch suggestion.kind {
        case .file(let file):
            return folder(of: file)
        case .alias(_, let file):
            return "Alias of “\(file.name)”"
        case .heading(_, let file), .block(_, let file):
            return isVaultWide ? file.name : nil
        case .tag:
            return nil
        }
    }

    private func badge(for suggestion: LinkSuggestion) -> String? {
        switch suggestion.kind {
        case .heading(let heading, _): "H\(heading.level)"
        case .tag(_, let count): "\(count)"
        default: nil
        }
    }

    /// `Projetos › Ideias`, or nothing for a file in the vault folder.
    private func folder(of file: VaultItem) -> String? {
        let components = file.path.split(separator: "/").dropLast()
        return components.isEmpty ? nil : components.joined(separator: " › ")
    }

    private func highlighted(_ title: String, at highlights: [Int]) -> AttributedString {
        let marked = Set(highlights)
        var result = AttributedString()
        for (offset, character) in title.enumerated() {
            var part = AttributedString(String(character))
            if marked.contains(offset) {
                part.inlinePresentationIntent = .stronglyEmphasized
            }
            result += part
        }
        return result
    }

    private func hints(for context: LinkCompletionContext) -> [SuggestionHint] {
        switch context.kind {
        case .file:
            [
                SuggestionHint(key: "#", text: "to link heading"),
                SuggestionHint(key: "^", text: "to link blocks"),
                SuggestionHint(key: "|", text: "to change display text"),
            ]
        case .heading, .block, .vaultHeading, .vaultBlock:
            [SuggestionHint(key: "|", text: "to change display text")]
        case .tag:
            []
        }
    }

    private func message(for context: LinkCompletionContext) -> String {
        switch context.kind {
        case .vaultHeading(query: ""): "Type to search headings in every note"
        case .vaultBlock(query: ""): "Type to search blocks in every note"
        default: "No match found"
        }
    }

    private func spokenLabel(_ suggestion: LinkSuggestion) -> String {
        switch suggestion.kind {
        case .file(let file):
            let kind = switch file.kind {
            case .note: "note"
            case .base: "base"
            case .canvas: "canvas"
            case .folder: "folder"
            case .attachment: "file"
            }
            return "\(suggestion.title), \(kind)" + (folder(of: file).map { ", in \($0)" } ?? "")
        case .alias(let alias, let file):
            return "\(alias), alias of \(file.name)"
        case .heading(let heading, let file):
            return "\(heading.text), heading level \(heading.level), in \(file.name)"
        case .block(let block, let file):
            return "\(block.text), block in \(file.name)"
        case .tag(let tag, let count):
            return "Tag \(tag), \(count == 1 ? "1 note" : "\(count) notes")"
        }
    }

    /// The editor or field keeps the keyboard, so VoiceOver wouldn't read the list on its own.
    private func announce(_ message: String) {
        guard !message.isEmpty else { return }
        lastAnnouncement = message
        AccessibilityNotification.Announcement(message).post()
    }
}

#if DEBUG
extension LinkSuggestionList {
    /// Development only: does what the pointer coming over row `index` does, for `EditorDriver`. `moved` passes a
    /// point beside the pointer, as if the mouse had just moved there.
    func debugHover(over index: Int, moved: Bool) {
        var pointer = NSEvent.mouseLocation
        if moved {
            pointer.x += 1
        }
        list.hover(over: index, pointer: pointer)
    }

    /// Development only: the list as the panel shows it, for `EditorDriver`.
    func debugSummary(for context: LinkCompletionContext?) -> String {
        guard let context else { return "closed" }
        let rows = list.rows.map { row in
            String(row.title.characters) + (row.detail.map { " (\($0))" } ?? "") + (row.badge.map { " [\($0)]" } ?? "")
        }
        let frame = panel.frame
        return "\(context.kind) shown=\(panel.isVisible) selected=\(list.selection.map(String.init) ?? "none") rows=\(rows.joined(separator: " | "))"
            + " hints=\(list.hints.map(\.key).joined()) message=\(rows.isEmpty ? list.message ?? "" : "")"
            + " spoken=\(lastAnnouncement)"
            + " frame=\(Int(frame.minX)),\(Int(frame.minY)) \(Int(frame.width))x\(Int(frame.height))"
    }
}
#endif
