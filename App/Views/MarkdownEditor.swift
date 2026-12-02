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

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text, isComposing: $isComposing)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let textView = ReadableTextView(usingTextLayoutManager: true)
        context.coordinator.textView = textView
        textView.onCompositionStart = { [weak coordinator = context.coordinator] in
            coordinator?.isComposing.wrappedValue = true
        }
        textView.onCompositionEnd = { [weak coordinator = context.coordinator] in
            DispatchQueue.main.async { coordinator?.compositionEnded() }
        }
        if vault != nil, !editsYAML {
            context.coordinator.suggester.attach(textView)
            textView.onResignFirstResponder = { [weak coordinator = context.coordinator] in
                coordinator?.suggester.close()
            }
        }
        textView.delegate = context.coordinator
        textView.textStorage?.delegate = context.coordinator

        textView.isRichText = false
        textView.allowsUndo = true
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.isContinuousSpellCheckingEnabled = spellcheck && !editsYAML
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
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true

        let scrollView = NSScrollView()
        scrollView.documentView = textView
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false

        textView.string = text
        #if DEBUG
        EditorDriver.sourceTextView = textView
        #endif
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
        guard let textView = scrollView.documentView as? ReadableTextView else { return }
        textView.readableLineLength = readableLineLength
        textView.pairing = pairing
        textView.convertsPastedHTML = convertsPastedHTML
        textView.dropsPlainText = editsYAML
        context.coordinator.setTypography(typography)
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
        var tabInsertsSpaces = false
        /// The Spellcheck setting last put on the text view.
        var appliedSpellcheck: Bool?
        /// Suggests links after `[[` and tags after `#`, once attached to the text view.
        let suggester = LinkSuggester()
        /// The vault's font size, which the text is styled at.
        var typography = Typography()
        /// The font size changed during a composition, so the whole text gets restyled once it ends.
        private var needsRestyleAll = false

        init(text: Binding<String>, isComposing: Binding<Bool>) {
            self.text = text
            self.isComposing = isComposing
        }

        var place: NotePlace? {
            restoringPlace ?? textView?.notePlace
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
            suggester.textDidChange(isInCode: tracker.isInsideCode)
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            // While an edit is still unstyled, the tracker can't say what's code.
            guard pendingEdit == nil else { return }
            suggester.selectionDidChange(isInCode: tracker.isInsideCode)
        }

        func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if suggester.handle(commandSelector) {
                return true
            }
            guard tabInsertsSpaces, commandSelector == #selector(NSResponder.insertTab(_:)) else { return false }
            textView.insertText("  ", replacementRange: textView.selectedRange())
            return true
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
            suggester.textDidChange(isInCode: tracker.isInsideCode)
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
    var onResignFirstResponder: (() -> Void)?
    /// Obsidian's Readable line length. Off, the lines fill the window.
    var readableLineLength = true {
        didSet {
            if readableLineLength != oldValue { updateInsets() }
        }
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

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned {
            onResignFirstResponder?()
        }
        return resigned
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        updateInsets()
    }

    private func updateInsets() {
        let inset = NSSize(width: Typography.sideInset(forWidth: frame.width, readable: readableLineLength), height: 28)
        if textContainerInset != inset {
            textContainerInset = inset
        }
    }
}
