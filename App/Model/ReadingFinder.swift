import AppKit
import SwiftUI
import VaultKit

/// Edit › Find in reading view, as Obsidian's: a bar over the note whose text is found in what the note shows,
/// ignoring case. The bar opens with the text selected in the note, if any. Every match is marked, typing goes to the
/// first one, Find Next and Find Previous wrap around at either end, and closing the bar clears the text. A match
/// under a folded heading, list item or callout opens the fold when it's reached, and one in a closed `<details>`
/// opens it. Embedded notes are searched where they show.
@MainActor
@Observable
final class ReadingFinder {
    /// The id of the view on the current match, which a code block or table that scrolls sideways scrolls to.
    static let currentMatchInTextID = "current find match"
    /// The code block languages that show as something else, like a base's table, whose code isn't searched.
    static let renderedLanguages = Set(CodeBlockViews.registered.keys)

    private(set) var isShowing = false
    var query = "" {
        didSet {
            if query != oldValue { search(selectingFirst: !isFillingFromSelection) }
        }
    }
    @ObservationIgnored private var isFillingFromSelection = false
    private(set) var matches: [ReadingFind.Match] = []
    /// The match Find Next and Find Previous reached last, by its place in `matches`.
    private(set) var current: Int?
    /// Goes up when ⌘F asks the find field for the keyboard.
    private(set) var fieldRequests = 0
    /// Where the current match is in reading view's content, for reading view to bring it to the middle.
    private(set) var scrollTarget: CGRect?
    /// Goes up each time reading view should scroll to `scrollTarget`.
    private(set) var scrollRequests = 0
    /// Goes up each time a match is chosen. Reading view marks the current match with it, so the match that reports
    /// where it's laid out is known to be the one chosen last.
    private(set) var choices = 0

    /// Goes up when the note or a file it embeds changes, so reading view marks the matches again.
    private(set) var revision = 0

    /// The note's blocks, as reading view shows them. Set by reading view.
    @ObservationIgnored var blocks: () -> [Block] = { [] }
    /// The open note, which its embeds resolve from, and what they show. Set by reading view.
    @ObservationIgnored var notePath = ""
    @ObservationIgnored var embeddedNotes: ReadingFind.EmbeddedNotes?
    /// The properties the panel above the note shows, which are searched first. Set by reading view.
    @ObservationIgnored var properties: () -> [ReadingFind.ShownProperty] = { [] }
    /// Opens the folds that hide a match. Set by reading view.
    @ObservationIgnored var reveal: ((ReadingFind.Match) -> Void)?
    /// Reading view's scroll view, whose selected text the bar opens with. Set by reading view.
    @ObservationIgnored weak var scrollView: NSScrollView?
    /// Gives reading view back the keyboard once the bar closes. Set by reading view.
    @ObservationIgnored var didClose: (() -> Void)?
    /// The part of reading view's content that's in sight.
    @ObservationIgnored var visibleRect: CGRect?
    /// The choice whose match hasn't been brought into sight yet, and where the match before it was laid out. The
    /// first report of a new choice can still come from there, before the new match is laid out.
    @ObservationIgnored private var unseenChoice: (choice: Int, previousRect: CGRect?)?
    /// Where the current match was laid out last.
    @ObservationIgnored private var currentRect: CGRect?

    /// Runs an Edit › Find command. Find Next and Find Previous show the bar while it has nothing to find.
    func perform(_ action: NSTextFinder.Action) {
        switch action {
        case .showFindInterface:
            show()
        case .nextMatch where !query.isEmpty:
            next()
        case .previousMatch where !query.isEmpty:
            previous()
        case .nextMatch, .previousMatch:
            show()
        default:
            NSSound.beep()
        }
    }

    /// Shows the bar with the keyboard in its field, its text selected. A bar that opens while text is selected in the
    /// note starts with that text, as Obsidian's does. Its matches are marked, but none is current until Find Next or
    /// Find Previous picks one.
    func show() {
        if !isShowing, let selection = selectedText, !selection.isEmpty {
            isFillingFromSelection = true
            query = selection
            isFillingFromSelection = false
        }
        isShowing = true
        fieldRequests += 1
    }

    /// The text selected in the note, on one line, as a text field takes it in Obsidian. The text with the keyboard
    /// comes first, then any other selection in the note.
    private var selectedText: String? {
        guard let scrollView else { return nil }
        func selection(in view: NSView) -> String? {
            guard !(view is NSText), let text = view.accessibilitySelectedText(), !text.isEmpty else { return nil }
            return text.filter { !$0.isNewline }
        }
        func firstSelection(under view: NSView) -> String? {
            selection(in: view) ?? view.subviews.lazy.compactMap(firstSelection).first
        }
        if let responder = scrollView.window?.firstResponder as? NSView, responder.isDescendant(of: scrollView),
           let text = selection(in: responder) {
            return text
        }
        return firstSelection(under: scrollView)
    }

    func close() {
        isShowing = false
        query = ""
        didClose?()
    }

    func next() {
        guard !matches.isEmpty else {
            NSSound.beep()
            return
        }
        choose(current.map { ($0 + 1) % matches.count } ?? 0, staysPut: matches.count == 1 && current != nil)
    }

    func previous() {
        guard !matches.isEmpty else {
            NSSound.beep()
            return
        }
        choose(current.map { ($0 + matches.count - 1) % matches.count } ?? matches.count - 1, staysPut: matches.count == 1 && current != nil)
    }

    /// `3 / 12`, as Obsidian's find bar counts: the current match, or 0 until one is picked, over all of them. Nothing
    /// while there's no text to find.
    var status: String {
        if query.isEmpty { return "" }
        return "\(current.map { $0 + 1 } ?? 0) / \(matches.count)"
    }

    /// `3 of 12 matches`, the count in words for VoiceOver.
    var spokenStatus: String {
        if query.isEmpty { return "" }
        if matches.isEmpty { return "No matches" }
        let position = current.map { "\($0 + 1) of " } ?? ""
        return position + (matches.count == 1 ? "1 match" : "\(matches.count) matches")
    }

    /// Finds the text again in the note's new text, or in a file it embeds that changed, keeping the place reached
    /// when it's still there.
    func noteDidChange() {
        if !query.isEmpty {
            revision += 1
            search(selectingFirst: false)
        }
    }

    /// `blocks` and the properties with the matches marked, the current one apart, as reading view shows them.
    func marked(_ blocks: [Block]) -> ReadingFind.Marked {
        _ = revision
        return mark(blocks, current: current)
    }

    private func mark(_ blocks: [Block], current: Int?) -> ReadingFind.Marked {
        ReadingFind.mark(
            blocks, query: query, current: current, renderedLanguages: Self.renderedLanguages,
            notePath: notePath, embeddedNotes: embeddedNotes, properties: query.isEmpty ? [] : properties()
        )
    }

    /// Called once the current match of `choice` is laid out at `rect` in reading view's content. The first time after
    /// a match is chosen, it scrolls there unless the match is already in sight, away from the edges.
    func currentMatchShows(at rect: CGRect, choice: Int) {
        defer { currentRect = rect }
        guard let unseen = unseenChoice, unseen.choice == choice, rect != unseen.previousRect else { return }
        unseenChoice = nil
        if let visibleRect, rect.minY >= visibleRect.minY + Self.edgeMargin, rect.maxY <= visibleRect.maxY - Self.edgeMargin {
            return
        }
        scrollTarget = rect
        scrollRequests += 1
    }

    /// How close to the top or bottom a match can be and still count as in sight, as in Obsidian.
    private static let edgeMargin: CGFloat = 40

    private func search(selectingFirst: Bool) {
        matches = mark(blocks(), current: nil).matches
        if matches.isEmpty {
            current = nil
            currentRect = nil
        } else if selectingFirst {
            choose(0)
        } else if let current, current >= matches.count {
            self.current = matches.count - 1
        }
    }

    /// Makes the match at `index` the current one. It `staysPut` when it's the current one already, laid out where
    /// it was.
    private func choose(_ index: Int, staysPut: Bool = false) {
        current = index
        choices += 1
        unseenChoice = (choices, staysPut ? nil : currentRect)
        reveal?(matches[index])
    }
}

/// Reads the notes that embeds show, for the find bar, and keeps each one until its file changes.
@MainActor
final class EmbeddedNoteReader {
    private struct Key: Hashable {
        let url: URL
        let subpath: LinkSubpath?
        let strictLineBreaks: Bool
    }

    private var read: [Key: (stamp: FileStamp?, phase: NoteEmbedModel.Phase)] = [:]

    /// What an embed in the note at `notePath` shows when it's a note's embed, as `NoteEmbedView` shows it.
    func note(for embed: Embed, in notePath: String, vault: VaultModel) -> ReadingFind.EmbeddedNote? {
        guard embed.remoteURL == nil, let file = vault.resolver.resolve(embed, from: notePath), EmbedKind(file: file) == .note else {
            return nil
        }
        let subpath = embed.subpath.flatMap(LinkSubpath.init)
        let key = Key(url: file.url, subpath: subpath, strictLineBreaks: vault.config.strictLineBreaks)
        let stamp = FileStamp(file.url)
        let phase: NoteEmbedModel.Phase
        if let cached = read[key], cached.stamp == stamp, stamp != nil {
            phase = cached.phase
        } else {
            phase = NoteEmbedModel.read(file.url, subpath: subpath, strictLineBreaks: key.strictLineBreaks)
            read[key] = (stamp, phase)
        }
        // The header shows even when the note can't.
        let blocks = if case .shown(let blocks) = phase { blocks } else { [Block]() }
        return ReadingFind.EmbeddedNote(path: file.path, subpath: subpath, title: NoteEmbedView.title(of: file, subpath: subpath), blocks: blocks)
    }
}
