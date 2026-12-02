import AppKit
import SwiftUI
import VaultKit

/// Source editor: an `NSTextView` with Markdown highlighting, find bar and undo.
struct MarkdownEditor: NSViewRepresentable {
    @Binding var text: String
    /// True while an accent or IME text is being composed, which `text` doesn't hold yet.
    @Binding var isComposing: Bool
    /// Text to select and scroll to, like a mention picked in the backlinks inspector.
    var selection: NSRange?
    /// Runs once `selection` is handled, so it can be cleared.
    var onSelect: () -> Void = {}
    /// Take the keyboard, as for a note opened from the quick switcher.
    var takesFocus = false
    /// Runs once the editor has the keyboard, so `takesFocus` can be cleared.
    var onFocus: () -> Void = {}
    /// Where the editor was when the window left the note, which Back and Forward bring back.
    var place: NotePlace?
    /// Runs once `place` is handled, so it can be cleared.
    var onPlace: () -> Void = {}
    /// The note shown, which sends changes made elsewhere through the editor so they can be undone.
    var session: NoteSession?
    /// The text is a `.base` file's YAML: no spell checking, and Tab types spaces, since YAML doesn't allow tabs
    /// in indentation.
    var editsYAML = false
    /// The vault's Readable line length setting.
    var readableLineLength = true
    /// The vault's Spellcheck setting, which `editsYAML` turns off.
    var spellcheck = true
    /// The vault's Auto pair settings. A base's YAML pairs nothing.
    var pairing = EditingRules.Pairing.off
    /// The vault's Convert pasted HTML to Markdown setting. A base's YAML takes HTML as text.
    var convertsPastedHTML = false
    /// The vault and the note's path, for the link and tag suggestions. A base's YAML gets none.
    var vault: VaultModel?
    var notePath = ""
    @Environment(\.typography) private var typography
    /// Set when the editor edits a canvas text card in place.
    var card: CardEditing?
    /// The note's name above the text, when the vault shows it.
    var inlineTitle: InlineTitle?
    /// The note's folds, which this editor doesn't show but its line moves carry, and what folds in the vault.
    var folding: NoteFolding?
    var foldKinds = FoldRanges.Kinds.all

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text, isComposing: $isComposing)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let textView = ReadableTextView(usingTextLayoutManager: true)
        context.coordinator.textView = textView
        textView.currentAnalysis = { [weak coordinator = context.coordinator] in coordinator?.currentAnalysis }
        textView.onCompositionStart = { [weak coordinator = context.coordinator] in
            coordinator?.isComposing.wrappedValue = true
        }
        textView.onCompositionEnd = { [weak coordinator = context.coordinator] in
            DispatchQueue.main.async { coordinator?.compositionEnded() }
        }
        if vault != nil, !editsYAML {
            context.coordinator.suggester.attach(textView)
        }
        textView.delegate = context.coordinator
        textView.textStorage?.delegate = context.coordinator

        textView.isRichText = false
        textView.allowsUndo = true
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.isContinuousSpellCheckingEnabled = spellcheck && !editsYAML
        textView.isNoteEditor = !editsYAML
        context.coordinator.appliedSpellcheck = spellcheck
        // Markdown is plain text: curly quotes or "--" turned into a dash would change the source.
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.drawsBackground = false
        textView.typingAttributes = typography.baseAttributes
        context.coordinator.typography = typography

        textView.minSize = .zero
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.textContainer?.widthTracksTextView = true

        let scrollView: NSScrollView
        if let card {
            // The scroll view keeps the text as wide as the card at any zoom.
            scrollView = card.makeScrollView()
            textView.margins = CardEditing.margins
            textView.setAccessibilityLabel("Card text")
            context.coordinator.card = card
        } else {
            scrollView = NSScrollView()
            scrollView.hasVerticalScroller = true
            scrollView.drawsBackground = false
            textView.autoresizingMask = [.width]
        }
        textView.onResignFirstResponder = { [weak coordinator = context.coordinator, weak textView] in
            coordinator?.suggester.close()
            if let textView { coordinator?.card?.textViewDidResign(textView) }
        }
        scrollView.documentView = textView

        textView.string = text
        #if DEBUG
        EditorDriver.sourceTextView = textView
        #endif
        if let card {
            textView.setSelectedRange(NSRange(location: 0, length: 0))
            card.focus(textView)
        }
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.text = $text
        context.coordinator.isComposing = $isComposing
        context.coordinator.tabInsertsSpaces = editsYAML
        context.coordinator.suggester.vault = vault
        context.coordinator.suggester.notePath = notePath
        session?.editor = context.coordinator
        session?.placeSource = context.coordinator
        if let card {
            context.coordinator.card = card
            card.onAttach(context.coordinator)
            card.update(scrollView)
        }
        guard let textView = scrollView.documentView as? ReadableTextView else { return }
        textView.readableLineLength = readableLineLength
        textView.pairing = pairing
        textView.convertsPastedHTML = convertsPastedHTML
        textView.dropsPlainText = editsYAML
        textView.isNoteEditor = !editsYAML
        textView.folding = folding
        textView.foldKinds = foldKinds
        context.coordinator.setTypography(typography)
        context.coordinator.updateTitle(inlineTitle, in: textView)
        // Only a change to the setting, so Edit › Spelling and Grammar's toggle holds until then.
        if spellcheck != context.coordinator.appliedSpellcheck {
            context.coordinator.appliedSpellcheck = spellcheck
            textView.isContinuousSpellCheckingEnabled = spellcheck && !editsYAML
        }
        // The binding lags behind while an accent is being composed, so don't push it back mid-composition.
        if textView.string != text, !textView.hasMarkedText() {
            context.coordinator.suggester.close()
            textView.string = text
            textView.undoManager?.removeAllActions()
        }
        if selection != context.coordinator.shownSelection {
            context.coordinator.shownSelection = selection
            if let selection {
                // Clearing the selection right here would change state in the middle of a view update.
                Task { [onSelect] in
                    textView.reveal(selection)
                    onSelect()
                }
            }
        }
        if takesFocus {
            Task { [onFocus] in
                textView.takeFocus()
                onFocus()
            }
        }
        if place != context.coordinator.shownPlace {
            context.coordinator.shownPlace = place
            if let place {
                Task { [onPlace, coordinator = context.coordinator] in
                    coordinator.restore(place)
                    onPlace()
                }
            }
        }
    }

    /// A composition cut short by closing the editor never ends, and the note would wait for it to reload.
    static func dismantleNSView(_ scrollView: NSScrollView, coordinator: Coordinator) {
        coordinator.isComposing.wrappedValue = false
        coordinator.suggester.close()
        (scrollView.documentView as? MarkdownTextView)?.removeUndoSteps()
    }

    final class Coordinator: NSObject, NSTextViewDelegate, NSTextStorageDelegate, NotePlaceSource {
        var text: Binding<String>
        var isComposing: Binding<Bool>
        weak var textView: NSTextView?
        /// The last `selection` handled, so each one is shown once.
        var shownSelection: NSRange?
        /// The last `place` handled, the same way.
        var shownPlace: NotePlace?
        /// A place Back or Forward is bringing back. It counts as the editor's place until the editor gets there.
        private var restoringPlace: NotePlace?
        private let tracker = LivePreviewTracker("")
        /// Edits not styled yet, because an accent was being composed.
        private var pendingEdit: LivePreviewTracker.Edit?
        /// The analysis, while it's caught up with the text.
        var currentAnalysis: LivePreviewTracker? {
            pendingEdit == nil ? tracker : nil
        }
        /// Set for a base's YAML, where Tab types spaces and Backspace only deletes.
        var tabInsertsSpaces = false
        /// The Spellcheck setting last put on the text view.
        var appliedSpellcheck: Bool?
        /// Suggests links after `[[` and tags after `#`, once attached to the text view.
        let suggester = LinkSuggester()
        /// The vault's font size, which the text is styled at.
        var typography = Typography()
        /// The font size changed during a composition, so the whole text gets restyled once it ends.
        private var needsRestyleAll = false
        /// Set while the editor edits a canvas text card.
        var card: CardEditing?
        private lazy var cardUndoManager = UndoManager()

        init(text: Binding<String>, isComposing: Binding<Bool>) {
            self.text = text
            self.isComposing = isComposing
            super.init()
            for name in [Notification.Name.NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange] {
                NotificationCenter.default.addObserver(self, selector: #selector(undoManagerDidChangeText(_:)), name: name, object: nil)
            }
        }

        /// With TextKit 2, Undo and Redo put text back without `textDidChange`, and the binding would then put the
        /// undone edit back in.
        @objc private func undoManagerDidChangeText(_ notification: Notification) {
            guard let textView, notification.object as? UndoManager === textView.undoManager, !textView.hasMarkedText(),
                  textView.string != text.wrappedValue else { return }
            text.wrappedValue = textView.string
            if let storage = textView.textStorage {
                restyle(storage)
            }
            suggester.textDidChange(isInCode: tracker.isInsideCode, isInMath: tracker.isInsideMath)
        }

        var place: NotePlace? {
            restoringPlace ?? textView?.notePlace
        }

        private var titleView: InlineTitleView?

        /// Shows `title` above the text, or takes the title away for nil. A card or a base never has one.
        fileprivate func updateTitle(_ title: InlineTitle?, in textView: ReadableTextView) {
            guard let title, card == nil, !tabInsertsSpaces else {
                if textView.titleView != nil { textView.titleView = nil }
                titleView = nil
                return
            }
            if let titleView {
                titleView.update(title, typography: typography)
                return
            }
            let view = InlineTitleView(title: title, typography: typography)
            view.onLeave = { [weak self] in self?.focusBody() }
            view.onResize = { [weak textView] in
                DispatchQueue.main.async { textView?.updateInsets() }
            }
            titleView = view
            textView.titleView = view
            view.update(title, typography: typography)
        }

        /// Gives the keyboard to the text, at the start of the note's body, past the frontmatter.
        private func focusBody() {
            guard let textView else { return }
            textView.window?.makeFirstResponder(textView)
            let start = tracker.frontmatter.map { NSMaxRange($0.range) } ?? 0
            textView.setSelectedRange(NSRange(location: start, length: 0))
            textView.scrollRangeToVisible(NSRange(location: start, length: 0))
        }

        /// Puts back the selection, then the line at the top, as Obsidian does.
        func restore(_ place: NotePlace) {
            guard let textView else { return }
            if let selection = place.selection {
                textView.setSelectedRange(selection.range(in: textView.string as NSString))
            }
            restoringPlace = place
            textView.scroll(toTopLine: place.topLine) { [weak self] in
                self?.restoringPlace = nil
            }
        }

        func textDidChange(_ notification: Notification) {
            // Mid-composition text holds a half-typed accent; autosave shouldn't write it.
            guard let textView = notification.object as? NSTextView, !textView.hasMarkedText() else { return }
            text.wrappedValue = textView.string
            isComposing.wrappedValue = false
            // Composition just ended: style what was skipped while it was in progress.
            if let storage = textView.textStorage {
                restyle(storage)
            }
            suggester.textDidChange(isInCode: tracker.isInsideCode, isInMath: tracker.isInsideMath)
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            // While an edit is still unstyled, the tracker can't say what's code.
            guard pendingEdit == nil else { return }
            suggester.selectionDidChange(isInCode: tracker.isInsideCode)
        }

        /// A card's typing undoes on a stack of its own. Nil, for a note, leaves the text view on the window's.
        func undoManager(for view: NSTextView) -> UndoManager? {
            card == nil ? nil : cardUndoManager
        }

        func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if suggester.handle(commandSelector) {
                return true
            }
            if commandSelector == #selector(NSResponder.cancelOperation(_:)), let card {
                card.onEnd(true)
                return true
            }
            if commandSelector == #selector(NSResponder.deleteBackward(_:)), let edit = markerRemoval(in: textView) {
                let caret = edit.caret.map { [NSRange(location: $0, length: 0)] }
                return textView.applyEdits([edit], to: textView.string, actionName: "Typing", selecting: caret)
            }
            guard tabInsertsSpaces, commandSelector == #selector(NSResponder.insertTab(_:)) else { return false }
            textView.insertText("  ", replacementRange: textView.selectedRange())
            return true
        }

        /// Backspace at the start of a block's text turns the block into plain text, as in the visual editor. Not in
        /// a base's YAML, code or a table.
        private func markerRemoval(in textView: NSTextView) -> TextEdit? {
            let selection = textView.selectedRange()
            guard !tabInsertsSpaces, selection.length == 0, pendingEdit == nil, !textView.hasMarkedText(),
                  !tracker.isInsideCode(selection.location), !tracker.isInsideTable(selection.location) else { return nil }
            return EditingRules.deleteBackward(in: textView.string, at: selection.location)
        }

        /// A composition can end without inserting anything new, as when a click lands mid-accent.
        /// `textDidChange` doesn't run then, so catch up here.
        func compositionEnded() {
            guard let textView, !textView.hasMarkedText(), let storage = textView.textStorage else { return }
            if textView.string != text.wrappedValue {
                text.wrappedValue = textView.string
            }
            isComposing.wrappedValue = false
            restyle(storage)
            suggester.textDidChange(isInCode: tracker.isInsideCode, isInMath: tracker.isInsideMath)
        }

        func textStorage(
            _ textStorage: NSTextStorage,
            didProcessEditing editedMask: NSTextStorageEditActions,
            range editedRange: NSRange,
            changeInLength delta: Int
        ) {
            guard editedMask.contains(.editedCharacters) else { return }
            let edit = LivePreviewTracker.Edit(range: editedRange, changeInLength: delta)
            pendingEdit = pendingEdit.map { $0.followed(by: edit) } ?? edit
            // Restyling mid-composition (accents, dead keys, CJK input) would break the marked text.
            guard textView?.hasMarkedText() != true else { return }
            restyle(textStorage)
        }

        /// Restyles only the blocks around the edits since the last restyle.
        private func restyle(_ storage: NSTextStorage) {
            guard let edit = pendingEdit else { return }
            pendingEdit = nil
            let range = tracker.update(storage.mutableString, after: edit)
            MarkdownStyles.apply(tracker.preview(in: range).styles, typography: typography, to: storage, in: range)
            if needsRestyleAll {
                restyleAll()
            }
        }

        func setTypography(_ typography: Typography) {
            guard typography != self.typography else { return }
            self.typography = typography
            restyleAll()
        }

        /// Styles the whole text at the font size. During a composition, it waits until the composition ends.
        private func restyleAll() {
            guard let textView, let storage = textView.textStorage else { return }
            guard !textView.hasMarkedText(), pendingEdit == nil else {
                needsRestyleAll = true
                return
            }
            needsRestyleAll = false
            MarkdownStyles.apply(tracker.preview.styles, typography: typography, to: storage)
            let caret = textView.selectedRange().location
            textView.typingAttributes = storage.length > 0
                ? storage.attributes(at: max(min(caret, storage.length) - 1, 0), effectiveRange: nil)
                : typography.baseAttributes
        }
    }
}

/// Keeps lines at a readable length by growing the side insets on wide windows.
private final class ReadableTextView: MarkdownTextView {
    var onCompositionStart: (() -> Void)?
    var onCompositionEnd: (() -> Void)?
    /// Obsidian's Readable line length. Off, the lines fill the window.
    var readableLineLength = true {
        didSet {
            if readableLineLength != oldValue { updateInsets() }
        }
    }
    /// Margins that stay put, in place of the ones the readable line length gives, as a canvas card's editor keeps
    /// the card's own.
    var margins: NSSize? {
        didSet {
            if margins != oldValue { updateInsets() }
        }
    }
    weak var folding: NoteFolding?
    var foldKinds = FoldRanges.Kinds.all

    /// The folds the visual editor and reading view show, as the visual editor loads them. This editor shows their
    /// lines, so its line moves keep them or unfold them rather than move them whole.
    override var keptFolds: [FoldRanges.Fold] {
        guard let folding else { return [] }
        let text = string as NSString
        let saved = folding.folded(in: text)
        let ranges = foldRanges(of: text)
        let lines = FoldState(lines: saved.lines, of: ranges, in: text).folds.filter { !$0.isCallout }
        let callouts = saved.callouts.map { FoldState(lines: $0, of: ranges, in: text).folds.filter(\.isCallout) }
            ?? ranges.folds.filter { $0.kind == .callout(startsFolded: true) }
        return FoldState(lines + callouts).folds
    }

    /// Keeps `folds`, every fold the note has after a line move, Undo or Redo, by the lines they start on now.
    override func restoreFolds(_ folds: [FoldRanges.Fold]) {
        guard let folding else { return }
        let text = string as NSString
        let callouts = FoldState(folds.filter(\.isCallout)).headerLines(in: text)
        // Until a callout is folded or opened, each one folds as its sign says.
        let bySign = FoldState(foldRanges(of: text).folds.filter { $0.kind == .callout(startsFolded: true) }).headerLines(in: text)
        let keepsCallouts = folding.folded(in: text).callouts != nil || callouts != bySign
        folding.update(lines: FoldState(folds.filter { !$0.isCallout }).headerLines(in: text), callouts: keepsCallouts ? callouts : nil, in: text)
    }

    private func foldRanges(of text: NSString) -> FoldRanges {
        FoldRanges(text, blocks: LivePreview.analyze(text as String).blocks, kinds: foldKinds)
    }

    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        // Setting empty marked text cancels the composition without `unmarkText`.
        if hasMarkedText() {
            onCompositionStart?()
        } else {
            onCompositionEnd?()
        }
    }

    override func unmarkText() {
        super.unmarkText()
        onCompositionEnd?()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        updateInsets()
    }

    /// The note's inline title, above the first line.
    var titleView: InlineTitleView? {
        didSet {
            oldValue?.removeFromSuperview()
            if let titleView { addSubview(titleView) }
            updateInsets()
        }
    }

    func updateInsets() {
        var readable = NSSize(width: Typography.sideInset(forWidth: frame.width, readable: readableLineLength), height: 28)
        if let titleView {
            let padding = textContainer?.lineFragmentPadding ?? 0
            let width = max(frame.width - 2 * (readable.width + padding), 100)
            let height = titleView.height(forWidth: width)
            titleView.frame = NSRect(x: readable.width + padding, y: readable.height, width: width, height: height)
            readable.height += height + 16
        }
        let inset = margins ?? readable
        if textContainerInset != inset {
            textContainerInset = inset
            // Without a change of size, TextKit 2 leaves the lines where they were.
            textLayoutManager?.textViewportLayoutController.layoutViewport()
        }
    }
}
