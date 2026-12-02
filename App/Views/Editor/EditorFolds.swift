import AppKit
import VaultKit

/// Folding in the visual editor: what the note has folded, the `.liveHidden` attribute that takes the folded lines
/// out of the layout, and the controls around the text. Only the view changes, so folding never touches the file.
@MainActor
final class EditorFolds: NSObject {
    typealias Fold = FoldRanges.Fold

    /// Shows the syntax in `range` again as the caret has it now, after a fold there opened. The folds still in the
    /// range go back on through `applyAttributes(in:to:)`.
    var restoreSyntax: (NSRange) -> Void = { _ in }
    /// The note's folds as reading view shares them, and the View menu's commands for this editor.
    var folding: NoteFolding?
    /// The edits the live preview's analysis hasn't caught up with, as while an accent is being composed. Until it
    /// has, its blocks don't match the text, so nothing here finds, changes or saves folds.
    var pendingEdit: () -> LivePreviewTracker.Edit? = { nil }
    let gutter = FoldGutter()
    private(set) var state = FoldState()
    /// From the vault's Fold heading and Fold indent settings. A callout with a sign always folds.
    private(set) var kinds = FoldRanges.Kinds.all

    private weak var textView: LiveTextView?
    private var tracker: LivePreviewTracker?
    private var cachedRanges: FoldRanges?
    /// The first line of the fold the pointer is over, which shows a chevron while it's there.
    private var hovered: Int?
    private var pendingSave: Task<Void, Never>?
    private var needsGutterUpdate = false
    /// Until a note loads, there are no folds to keep, and saving would forget the ones stored for it.
    private var isLoaded = false

    func attach(_ textView: LiveTextView, layout: LiveLayoutManager, tracker: LivePreviewTracker) {
        self.textView = textView
        self.tracker = tracker
        gutter.attach(textView, layout: layout, tracker: tracker)
        gutter.onToggle = { [weak self] fold in self?.toggle(fold) }
        textView.onHover = { [weak self] point in self?.hover(at: point) }
        let positionWidgets = layout.onLayout
        layout.onLayout = { [weak gutter] in
            positionWidgets?()
            gutter?.setNeedsPositioning()
        }
        // An edit's new fold lines wait a moment to be saved, and quitting shouldn't lose them.
        NotificationCenter.default.addObserver(self, selector: #selector(applicationWillTerminate), name: NSApplication.willTerminateNotification, object: nil)
    }

    @objc private func applicationWillTerminate(_ notification: Notification) {
        save()
    }

    /// What can fold in the note as it is now, worked out once for each version of the text.
    var ranges: FoldRanges {
        if let cachedRanges { return cachedRanges }
        guard let tracker, let text = textView?.textStorage?.mutableString else { return FoldRanges("", kinds: []) }
        let ranges = FoldRanges(text, blocks: tracker.blocks(in: NSRange(location: 0, length: tracker.length)), kinds: kinds)
        cachedRanges = ranges
        return ranges
    }

    private var text: NSString {
        textView?.textStorage?.mutableString ?? ""
    }

    private var isAnalysisCurrent: Bool {
        pendingEdit() == nil
    }

    // MARK: Loading and settings

    /// Folds what was folded when the note last showed, in this editor or reading view. Until a callout is folded or
    /// opened, the callouts whose `-` says so start folded.
    func load() {
        isLoaded = true
        cachedRanges = nil
        hovered = nil
        let saved: (lines: [Int], callouts: [Int]?) = folding?.folded(in: text) ?? ([], nil)
        var restored = FoldState(lines: saved.lines, of: ranges, in: text)
        restored.removeAll { $0.isCallout }
        let callouts = saved.callouts.map { FoldState(lines: $0, of: ranges, in: text).folds.filter(\.isCallout) }
            ?? ranges.folds.filter { $0.kind == .callout(startsFolded: true) }
        callouts.forEach { restored.insert($0) }
        state = restored
        if let storage = textView?.textStorage, !state.isEmpty {
            storage.beginEditing()
            applyAttributes(in: NSRange(location: 0, length: storage.length), to: storage)
            storage.endEditing()
        }
        setNeedsGutterUpdate()
    }

    /// Takes the vault's Fold heading and Fold indent settings, and unfolds what they no longer let fold.
    func update(_ kinds: FoldRanges.Kinds) {
        // Once the analysis catches up, the editor updates and asks again.
        guard kinds != self.kinds, isAnalysisCurrent else { return }
        self.kinds = kinds
        cachedRanges = nil
        let unfolded = state.keepOnly(foldsIn: ranges)
        unfolded.forEach { restoreSyntax($0.body) }
        if !unfolded.isEmpty { save() }
        setNeedsGutterUpdate()
    }

    // MARK: Edits

    /// Moves the folds along with an edit that made the current text, and unfolds the ones it reached into and the
    /// ones whose first line no longer starts a fold. Returns the lines those hid, whose syntax has to show again.
    func textDidChange(_ edit: LivePreviewTracker.Edit) -> [NSRange] {
        cachedRanges = nil
        setNeedsGutterUpdate()
        guard !state.isEmpty else { return [] }
        // Where the lines of the folds the edit reached into are now, so their syntax can show again.
        var reopened = state.apply(edit, in: text).map { edit.map($0.body) }
        if !state.isEmpty {
            reopened += state.keepOnly(foldsIn: ranges).map(\.body)
        }
        scheduleSave()
        return reopened
    }

    /// Puts the attribute that folds lines back on the folded lines in `range`, which a restyle or the caret just
    /// rewrote.
    func applyAttributes(in range: NSRange, to storage: NSTextStorage) {
        for fold in state.folds where NSMaxRange(fold.body) <= storage.length {
            let overlap = NSIntersectionRange(fold.body, range)
            if overlap.length > 0 {
                storage.addAttribute(.liveHidden, value: LiveHidden.folded.rawValue, range: overlap)
            }
        }
    }

    // MARK: Folding

    func toggle(_ fold: Fold) {
        guard isAnalysisCurrent else {
            NSSound.beep()
            return
        }
        if state.fold(withHeaderAt: fold.header.location) != nil {
            unfold(fold)
        } else {
            self.fold([fold])
        }
    }

    /// View › Toggle Fold: the fold that starts on the caret's line, or else the innermost one around the caret.
    func toggleAtCaret() {
        guard let textView, isAnalysisCurrent else {
            NSSound.beep()
            return
        }
        let caret = textView.selectedRange().location
        let ranges = ranges
        guard let fold = ranges.fold(onLineAt: caret) ?? ranges.innermostFold(containing: caret) else {
            NSSound.beep()
            return
        }
        toggle(fold)
    }

    /// Folds whatever starts at `locations` and isn't folded yet, as after a line move took a fold's lines apart.
    func fold(headersAt locations: [Int]) {
        guard isAnalysisCurrent, !locations.isEmpty else { return }
        let starts = Set(locations)
        fold(ranges.folds.filter { starts.contains($0.header.location) && state.fold(withHeaderAt: $0.header.location) == nil })
    }

    /// Folds `folds` again just as they were, in place of what folds on their first lines now, once Undo or Redo of
    /// a line move brought back the text they were folded in.
    func restore(_ folds: [Fold]) {
        guard isAnalysisCurrent else { return }
        let restored = state.refoldable(folds, of: ranges, in: text)
        for fold in restored {
            if let current = state.remove(headerAt: fold.header.location) {
                restoreSyntax(current.body)
            }
        }
        fold(restored)
    }

    /// View › Fold All Headings and Lists, nested ones included, as in Obsidian.
    func foldAll() {
        guard isAnalysisCurrent else {
            NSSound.beep()
            return
        }
        fold(ranges.folds.filter { !$0.isCallout && state.fold(withHeaderAt: $0.header.location) == nil })
    }

    /// View › Unfold All, callouts included.
    func unfoldAll() {
        let folds = state.folds
        guard !folds.isEmpty else { return }
        // The lines would stay hidden, since their syntax can't show again until the analysis catches up.
        guard isAnalysisCurrent else {
            NSSound.beep()
            return
        }
        state = FoldState()
        // Outer folds hold the inner ones, so showing their lines shows everything.
        for fold in folds where !folds.contains(where: { $0 != fold && NSLocationInRange(fold.header.location, $0.body) }) {
            restoreSyntax(fold.body)
        }
        didChange()
    }

    /// Unfolds every fold that hides part of `range`, as when a link or a search result goes to a line inside one.
    func reveal(_ range: NSRange) {
        guard isAnalysisCurrent else { return }
        var unfolded: [Fold] = []
        for location in [range.location, NSMaxRange(range)] {
            while let fold = state.fold(hiding: location, in: text) {
                state.remove(headerAt: fold.header.location)
                unfolded.append(fold)
            }
        }
        guard !unfolded.isEmpty else { return }
        unfolded.forEach { restoreSyntax($0.body) }
        didChange()
    }

    /// Whether a fold hides where `range` starts, as for a match Find selected.
    func isInsideFolds(_ range: NSRange) -> Bool {
        !state.isEmpty && state.fold(hiding: range.location, in: text) != nil
    }

    /// Where a caret going to `location` lands, outside every fold.
    func snappedCaret(_ location: Int, movingBackward: Bool) -> Int {
        state.isEmpty ? location : state.snappedCaret(location, movingBackward: movingBackward, in: text)
    }

    private func fold(_ folds: [Fold]) {
        guard let textView, let storage = textView.textStorage, !folds.isEmpty else { return }
        storage.beginEditing()
        for fold in folds where NSMaxRange(fold.body) <= storage.length {
            state.insert(fold)
            storage.addAttribute(.liveHidden, value: LiveHidden.folded.rawValue, range: fold.body)
        }
        storage.endEditing()
        // The caret goes to the end of the line that stays, rather than into what folded away.
        let selection = textView.selectedRange()
        if selection.length == 0, state.fold(hiding: selection.location, in: text) != nil {
            textView.setSelectedRange(NSRange(location: snappedCaret(selection.location, movingBackward: true), length: 0))
        }
        didChange()
    }

    private func unfold(_ fold: Fold) {
        // The fold as it was folded, whose lines can differ from what folds there now, as after a heading's level changed.
        guard let folded = state.remove(headerAt: fold.header.location) else { return }
        restoreSyntax(folded.body)
        didChange()
    }

    private func didChange() {
        save()
        setNeedsGutterUpdate()
    }

    // MARK: Controls

    private func hover(at point: NSPoint?) {
        guard isAnalysisCurrent else { return }
        let header = point.flatMap(header(at:))
        guard header != hovered else { return }
        hovered = header
        setNeedsGutterUpdate()
    }

    /// The first line of a fold, other than a callout's, that `point`, in the text view's coordinates, is on.
    private func header(at point: NSPoint) -> Int? {
        guard let textView, let layout = textView.layoutManager, let container = textView.textContainer else { return nil }
        let origin = textView.textContainerOrigin
        let inContainer = NSPoint(x: point.x - origin.x, y: point.y - origin.y)
        let glyph = layout.glyphIndex(for: inContainer, in: container)
        guard glyph < layout.numberOfGlyphs else { return nil }
        let line = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        guard line.height > 0, inContainer.y >= line.minY, inContainer.y < line.maxY else { return nil }
        let fold = ranges.fold(onLineAt: layout.characterIndexForGlyph(at: glyph))
        return fold.flatMap { $0.isCallout ? nil : $0.header.location }
    }

    private func setNeedsGutterUpdate() {
        guard !needsGutterUpdate else { return }
        needsGutterUpdate = true
        DispatchQueue.main.async { [weak self] in self?.updateGutter() }
    }

    /// A chevron and an ellipsis for each folded line, a chevron on the line under the pointer, and one after each
    /// callout's title.
    private func updateGutter() {
        needsGutterUpdate = false
        // The edit that brings the analysis up to date asks for an update again.
        guard isAnalysisCurrent else { return }
        // Most of the time nothing is folded and the pointer is elsewhere, and then only callouts have controls,
        // which a keystroke can find without going through every list.
        let ranges = state.isEmpty && hovered == nil ? calloutRanges : ranges
        var controls: [FoldGutter.Control] = []
        for fold in ranges.folds {
            let folded = state.fold(withHeaderAt: fold.header.location)
            guard fold.isCallout || folded != nil || fold.header.location == hovered else { continue }
            controls.append(.init(fold: folded ?? fold, isFolded: folded != nil, title: title(of: fold)))
        }
        gutter.show(controls)
    }

    private var calloutRanges: FoldRanges {
        if let cachedRanges { return cachedRanges }
        guard let tracker else { return FoldRanges("", kinds: []) }
        let callouts = tracker.blocks(in: NSRange(location: 0, length: tracker.length)).filter { block in
            if case .callout(_, _?) = block.kind { true } else { false }
        }
        return FoldRanges(text, blocks: callouts, kinds: .callouts)
    }

    /// The text of a fold's first line without its Markdown marks. A callout with no title uses its type, which is
    /// what shows as its title.
    private func title(of fold: Fold) -> String {
        let line = text.substring(with: NSRange(location: fold.header.location, length: FoldRanges.lineContentEnd(fold.header, in: text) - fold.header.location))
        let title = line.replacing(/^[ \t>]*(?:#{1,6}[ \t]+|(?:[-*+]|\d{1,9}[.)])[ \t]+(?:\[.\][ \t]+)?|\[![^\]]*\][+-]?[ \t]*)?/, with: "")
            .trimmingCharacters(in: .whitespaces)
        if title.isEmpty, fold.isCallout, let type = line.firstMatch(of: /\[!([^\]]+)\]/) {
            return String(type.1).capitalized
        }
        return title
    }

    // MARK: Saving

    /// Hands the folds, by line, to the note's model, which keeps them for reading view and, all but the callouts',
    /// for the next launch.
    func save() {
        pendingSave?.cancel()
        pendingSave = nil
        // The folds' places are from before the pending edit, which would put them on the wrong lines.
        guard isLoaded, let folding, isAnalysisCurrent else { return }
        let lines = FoldState(state.folds.filter { !$0.isCallout }).headerLines(in: text)
        let callouts = FoldState(state.folds.filter(\.isCallout)).headerLines(in: text)
        folding.update(lines: lines, callouts: callouts, in: text)
    }

    /// An edit moves the folds' lines. Saving a moment after the last keystroke keeps typing fast.
    private func scheduleSave() {
        pendingSave?.cancel()
        pendingSave = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            self?.save()
        }
    }
}
