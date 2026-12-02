import AppKit
import SwiftUI
import VaultKit

nonisolated extension NSAttributedString.Key {
    /// Markdown syntax the visual editor hides. The characters stay in the file.
    /// The value is a `LiveHidden`.
    static let liveHidden = NSAttributedString.Key("ObsidianSwiftLiveHidden")
}

nonisolated enum LiveHidden: Int {
    /// Takes no width, but the line stays.
    case inline = 1
    /// Whole lines that take no height either: code fences and the frontmatter.
    case folded = 2
    /// A numbered task's box, whose first character keeps room for the checkbox drawn after the number.
    case checkbox = 3
    /// The `#` before a link's heading or block, which keeps room for the ` › ` drawn in its place.
    case subpathSeparator = 4

    init(_ syntax: LivePreview.HiddenSyntax) {
        self = if syntax.foldsLines {
            .folded
        } else if syntax.holdsCheckbox {
            .checkbox
        } else if syntax.holdsSubpathSeparator {
            .subpathSeparator
        } else {
            .inline
        }
    }
}

/// The Notion-style editor. The note stays plain Markdown; its syntax hides while you write,
/// and typing Markdown (`# `, `- `, `[] `, `**bold**`) formats it on the spot.
struct VisualEditor: NSViewRepresentable {
    @Binding var text: String
    /// True while an accent or IME text is being composed, which `text` doesn't hold yet.
    @Binding var isComposing: Bool
    let resolver: LinkResolver
    /// The note's path, which its embeds resolve from, and the vault that opens their files.
    var notePath = ""
    var vault: VaultModel?
    /// Goes up when a file in the vault changes, so embedded images can load their new version.
    var indexGeneration = 0
    /// Gets the note's embeds whenever they change.
    var onEmbedsChange: ([Embed]) -> Void = { _ in }
    /// Gets the embed whose widget is selected whenever that changes.
    var onEmbedSelection: (SelectedEmbed?) -> Void = { _ in }
    /// Text to select and scroll to, like a mention picked in the backlinks inspector.
    var selection: NSRange?
    /// Runs once `selection` is handled, so it can be cleared.
    var onSelect: () -> Void = {}
    /// Take the keyboard, as for a note opened from the quick switcher.
    var takesFocus = false
    /// Runs once the editor has the keyboard, so `takesFocus` can be cleared.
    var onFocus: () -> Void = {}
    /// A heading or block to scroll to, as after following `[[Note#Heading]]`.
    var anchor: EditorAnchor?
    /// Runs once `anchor` is handled, so it can be cleared.
    var onAnchor: () -> Void = {}
    /// The note shown, which sends changes made elsewhere through the editor so they can be undone.
    var session: NoteSession?
    /// The properties panel above the text, which this editor fills from the frontmatter and writes edits from.
    let properties: PropertiesPanelModel
    /// The vault's Properties in document setting, passed so a change to it updates the editor.
    var propertiesDisplay = AppSettings.PropertiesInDocument.visible
    /// The vault's Readable line length setting.
    var readableLineLength = true
    /// The vault's Spellcheck setting.
    var spellcheck = true
    /// The note's folds, which reading view shares, and the View menu's fold commands.
    var folding: NoteFolding?
    /// What folds, from the vault's Fold heading and Fold indent settings.
    var foldKinds = FoldRanges.Kinds.all
    /// The vault's Line numbers and Indentation guides settings.
    var gutter = GutterOptions()
    /// Set when the editor edits a canvas text card in place.
    var card: CardEditing?
    /// The note's name above the text, when the vault shows it.
    var inlineTitle: InlineTitle?
    let onFollow: (NoteLink) -> Void
    @Environment(\.typography) private var typography

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text, isComposing: $isComposing, panel: properties, onFollow: onFollow)
    }

    func makeNSView(context: Context) -> NSScrollView {
        // TextKit 1, because its layout manager can hide characters and fold whole lines.
        let storage = NSTextStorage()
        let layout = LiveLayoutManager()
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        layout.addTextContainer(container)

        let textView = LiveTextView(frame: .zero, textContainer: container)
        textView.delegate = context.coordinator
        textView.isRichText = false
        textView.allowsUndo = true
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.isContinuousSpellCheckingEnabled = spellcheck
        context.coordinator.appliedSpellcheck = spellcheck
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        // Links keep their own color, so unresolved ones stay dimmed, and get no underline, as in Obsidian.
        textView.linkTextAttributes = [.cursor: NSCursor.pointingHand]
        textView.drawsBackground = false
        textView.typingAttributes = typography.baseAttributes
        textView.minSize = .zero
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false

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
        scrollView.documentView = textView

        context.coordinator.widgets.context = BlockContext(resolver: resolver, notePath: notePath, vault: vault)
        context.coordinator.widgets.onEmbedsChange = onEmbedsChange
        context.coordinator.widgets.onSelectionChange = onEmbedSelection
        context.coordinator.attach(textView, layout: layout, resolver: resolver)
        context.coordinator.setTypography(typography)
        context.coordinator.suggester.vault = vault
        context.coordinator.suggester.notePath = notePath
        context.coordinator.folds.update(foldKinds)
        context.coordinator.takeFoldCommands(from: folding)
        layout.gutter = gutter
        textView.showsLineNumbers = gutter.showsLineNumbers
        context.coordinator.load(text)
        card?.focus(textView)
        #if DEBUG
        EditorDriver.textView = textView
        EditorDriver.pagePreview = context.coordinator.pagePreview
        #endif
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        let coordinator = context.coordinator
        session?.editor = coordinator
        session?.placeSource = coordinator
        if let card {
            coordinator.card = card
            card.onAttach(coordinator)
            card.update(scrollView)
        }
        coordinator.text = $text
        coordinator.isComposing = $isComposing
        coordinator.onFollow = onFollow
        coordinator.suggester.vault = vault
        coordinator.suggester.notePath = notePath
        if let textView = scrollView.documentView as? LiveTextView {
            textView.pairing = vault.map { EditingRules.Pairing($0.config.app) } ?? .off
            textView.convertsPastedHTML = vault?.config.app.autoConvertHtml ?? false
        }
        coordinator.update(resolver, notePath: notePath)
        coordinator.setTypography(typography)
        coordinator.updateTitle(inlineTitle)
        coordinator.updateDisplay()
        coordinator.folds.update(foldKinds)
        (scrollView.documentView as? LiveTextView)?.readableLineLength = readableLineLength
        if let textView = scrollView.documentView as? LiveTextView, let layout = textView.layoutManager as? LiveLayoutManager,
           layout.gutter != gutter {
            layout.gutter = gutter
            textView.showsLineNumbers = gutter.showsLineNumbers
            textView.needsDisplay = true
        }
        // Only a change to the setting, so Edit › Spelling and Grammar's toggle holds until then.
        if spellcheck != coordinator.appliedSpellcheck, let textView = scrollView.documentView as? NSTextView {
            coordinator.appliedSpellcheck = spellcheck
            textView.isContinuousSpellCheckingEnabled = spellcheck
        }
        coordinator.widgets.reload(generation: indexGeneration)
        coordinator.widgets.onEmbedsChange = onEmbedsChange
        coordinator.widgets.onSelectionChange = onEmbedSelection
        if let textView = scrollView.documentView as? NSTextView, textView.string != text, !textView.hasMarkedText() {
            coordinator.load(text)
        }
        if selection != coordinator.shownSelection {
            coordinator.shownSelection = selection
            if let selection, let textView = scrollView.documentView as? NSTextView {
                // After `load`, which puts the caret at the top. Clearing the selection right here would
                // change state in the middle of a view update.
                Task { [onSelect] in
                    coordinator.folds.reveal(selection)
                    textView.reveal(selection)
                    onSelect()
                }
            }
        }
        if takesFocus, let textView = scrollView.documentView as? NSTextView {
            Task { [onFocus] in
                textView.takeFocus()
                onFocus()
            }
        }
        if anchor != coordinator.shownAnchor {
            coordinator.shownAnchor = anchor
            if let anchor {
                Task { [onAnchor] in
                    coordinator.show(anchor)
                    onAnchor()
                }
            }
        }
    }

    /// A composition cut short by closing the editor never ends, and the note would wait for it to reload.
    static func dismantleNSView(_ scrollView: NSScrollView, coordinator: Coordinator) {
        coordinator.isComposing.wrappedValue = false
        coordinator.suggester.close()
        coordinator.pagePreview.close()
        // Before reading view, which may show the note next, reads the folds.
        coordinator.folds.save()
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate, NSTextStorageDelegate, NotePlaceSource {
        var text: Binding<String>
        var isComposing: Binding<Bool>
        var onFollow: (NoteLink) -> Void
        private(set) var resolver = LinkResolver(tree: [])
        /// The last `selection` handled, so each one is shown once.
        var shownSelection: NSRange?
        /// The last `anchor` handled, the same way.
        var shownAnchor: EditorAnchor?
        /// A place Back or Forward is bringing back. It counts as the editor's place until the editor gets there.
        private var restoringPlace: NotePlace?
        /// The Spellcheck setting last put on the text view.
        var appliedSpellcheck: Bool?
        /// The vault's font size, which the text is styled at.
        private(set) var typography = Typography()
        /// The font size changed during a composition, so the whole note gets restyled once it ends.
        private var needsRestyleAll = false
        /// Set while the editor edits a canvas text card. A card has no properties panel: its frontmatter folds away
        /// as Obsidian's canvas folds it, and `---` typed at the top stays a rule.
        var card: CardEditing?
        private lazy var cardUndoManager = UndoManager()

        private weak var textView: LiveTextView?
        private var layout: LiveLayoutManager?
        private let tracker = LivePreviewTracker("")
        /// The edits since the last restyle, which the tracker hasn't seen yet.
        private var pendingEdit: LivePreviewTracker.Edit?
        /// The selection the hidden syntax shows for. A restyle rewrites only the blocks around an edit, so
        /// everywhere else the `.liveHidden` attributes still match this selection, moved along with the edits.
        private var appliedSelection = NSRange(location: 0, length: 0)
        /// Whether the text had the keyboard when the hidden syntax was shown for `appliedSelection`.
        private var appliedKeyboard = false
        let panel: PropertiesPanelModel
        /// Shows `panel` above the first line, created once so a field keeps the keyboard while its edit lands.
        private var header: PropertiesHeaderHost?
        /// The frontmatter `panel` last read, so a keystroke in the body doesn't parse it again.
        private var readFrontmatter: String?
        /// The display setting the frontmatter's folding was last worked out for.
        private var shownDisplay: AppSettings.PropertiesInDocument?
        /// Between a keystroke and the restyle after it, the analysis describes the old text.
        private var isEditing = false
        /// Set while the panel's own edit, or a link update after a rename, changes the folded frontmatter. Edits
        /// typed in the body may not cut into it.
        private var skipsFrontmatterGuard = false
        /// The vault's files changed since the links got their colors.
        private var linksNeedColor = false
        /// Images and other embeds, drawn over the text they stand for.
        let widgets = EditorWidgetHost()
        /// Suggests links after `[[` and tags after `#`.
        let suggester = LinkSuggester()
        /// Adds pasted and dropped files and pictures to the vault and links them.
        let attachments = AttachmentInserter()
        /// Shows a linked note in a popover while ⌘ is held over its link.
        let pagePreview = EditorPagePreview()
        /// Folded headings, list items and callouts, and their controls.
        let folds = EditorFolds()

        init(text: Binding<String>, isComposing: Binding<Bool>, panel: PropertiesPanelModel, onFollow: @escaping (NoteLink) -> Void) {
            self.text = text
            self.isComposing = isComposing
            self.panel = panel
            self.onFollow = onFollow
            super.init()
            panel.write = { [weak self] edit in self?.applyProperty(edit) }
            panel.follow = { [weak self] link in self?.onFollow(link) }
            panel.leave = { [weak self] in self?.focusBody() }
            panel.onRowsChange = { [weak self] in self?.updateHeader() }
        }

        func attach(_ textView: LiveTextView, layout: LiveLayoutManager, resolver: LinkResolver) {
            self.textView = textView
            self.layout = layout
            self.resolver = resolver
            layout.tracker = tracker
            textView.currentAnalysis = { [weak self] in self?.pendingEdit == nil ? self?.tracker : nil }
            widgets.attach(textView, layout: layout)
            widgets.pendingEdit = { [weak self] in self?.pendingEdit }
            folds.attach(textView, layout: layout, tracker: tracker)
            folds.pendingEdit = { [weak self] in self?.pendingEdit }
            folds.restoreSyntax = { [weak self] range in self?.restoreSyntax(in: range) }
            suggester.attach(textView)
            attachments.attach(textView, widgets: widgets)
            pagePreview.attach(textView)
            pagePreview.context = { [weak self] in self?.widgets.context }
            pagePreview.onFollow = { [weak self] link in self?.onFollow(link) }
            textView.onResignFirstResponder = { [weak self, weak textView] in
                self?.suggester.close()
                self?.pagePreview.close()
                if let textView { self?.card?.textViewDidResign(textView) }
            }
            // Once the window's responder has changed, and after a click that gave the keyboard has moved the caret.
            textView.onKeyboardChange = { [weak self] in
                DispatchQueue.main.async { self?.updateHiddenSyntax() }
            }
            textView.textStorage?.delegate = self
            // Text typed under a table moves to its own line first, and pairs from the next keystroke on.
            textView.allowsPairing = { [weak self, weak textView] typed in
                guard let self, let textView else { return false }
                return self.widgets.tableSeparation(typing: typed, at: textView.selectedRange().location, insertsTyped: true) == nil
            }
            textView.onToggleTask = { [weak self] location in
                guard let self, let textView = self.textView,
                      let edit = EditingRules.toggleTask(in: textView.string, at: location) else { return }
                self.apply(edit)
            }
            textView.onCompositionStart = { [weak self] in
                self?.isComposing.wrappedValue = true
            }
            // An accent composed on the blank line under a table moves to a line of its own first, as typing does.
            textView.onCompositionWillStart = { [weak self] marked in
                guard let self, let textView = self.textView, textView.selectedRange().length == 0,
                      let edit = self.widgets.tableSeparation(typing: marked, at: textView.selectedRange().location, insertsTyped: false) else { return }
                self.apply(edit)
            }
            // A composition can end without inserting anything new, as when a click lands mid-accent.
            // `textDidChange` doesn't run then, so catch up here.
            textView.onCompositionEnd = { [weak self] in
                DispatchQueue.main.async {
                    guard let self, let textView = self.textView, !textView.hasMarkedText() else { return }
                    defer { self.isComposing.wrappedValue = false }
                    guard self.isEditing || self.pendingEdit != nil || textView.string != self.text.wrappedValue else { return }
                    self.text.wrappedValue = textView.string
                    self.restyle()
                    self.suggester.textDidChange(isInCode: self.tracker.isInsideCode, isInMath: self.tracker.isInsideMath)
                }
            }
        }

        /// Scrolls the anchor's first line to the top and flashes its lines, or scrolls to the top of the note.
        /// An anchor from Back or Forward brings back its place instead.
        func show(_ anchor: EditorAnchor) {
            if let place = anchor.place {
                restore(place)
                return
            }
            if let range = anchor.range {
                folds.reveal(range)
            }
            textView?.show(anchor)
        }

        var place: NotePlace? {
            restoringPlace ?? textView?.notePlace
        }

        /// Puts back the selection, then the line at the top, as Obsidian does.
        private func restore(_ place: NotePlace) {
            guard let textView else { return }
            if let selection = place.selection {
                textView.setSelectedRange(outsideHiddenFrontmatter(selection.range(in: textView.string as NSString)))
            }
            restoringPlace = place
            textView.scroll(toTopLine: place.topLine) { [weak self] in
                self?.restoringPlace = nil
            }
        }

        /// The source editor can leave the caret in the frontmatter, which would show here as YAML. The caret goes
        /// below the properties instead, where it is when the note opens.
        private func outsideHiddenFrontmatter(_ range: NSRange) -> NSRange {
            guard let frontmatter = tracker.frontmatter else { return range }
            let body = NSMaxRange(frontmatter.range)
            guard range.location < body, isHidden(frontmatter, for: NSRange(location: body, length: 0), hasKeyboard: hasKeyboard) else { return range }
            return NSRange(location: tracker.snappedCaret(body, movingBackward: false), length: 0)
        }

        /// Selects the label of a footnote's definition, from a reference to it, or the first reference, from the
        /// definition's label.
        private func show(_ footnote: FootnoteLink) {
            guard let textView, let range = Footnotes.target(of: footnote, in: textView.string) else {
                NSSound.beep()
                return
            }
            folds.reveal(range)
            textView.reveal(range)
        }

        /// Hands the View menu's fold commands to this editor.
        func takeFoldCommands(from folding: NoteFolding?) {
            folds.folding = folding
            folding?.toggleFold = { [weak self] in self?.folds.toggleAtCaret() }
            folding?.foldAll = { [weak self] in self?.folds.foldAll() }
            folding?.unfoldAll = { [weak self] in self?.folds.unfoldAll() }
        }

        // MARK: Properties

        /// Reads the frontmatter into the panel when it changed, so the panel and the folding go by the current text.
        private func readProperties() {
            guard let storage = textView?.textStorage else { return }
            let range = tracker.frontmatter?.range
            let source = range.flatMap { NSMaxRange($0) <= storage.length ? storage.mutableString.substring(with: $0) : nil } ?? ""
            guard source != readFrontmatter else { return }
            readFrontmatter = source
            panel.properties = NoteProperties.read(source)
        }

        /// Shows the panel above the text while there is something in it to show. Frontmatter that doesn't read
        /// as properties shows as YAML in the text instead, where it can be fixed, and so does a selection inside it.
        /// Also shows or hides the empty note's hint, which changes with the same edits.
        private func updateHeader() {
            guard let textView else { return }
            updateHint(in: textView)
            let showsYAML = tracker.frontmatter.map { !isHidden($0, for: appliedSelection, hasKeyboard: appliedKeyboard) } ?? false
            let shows = card == nil && panel.isVisible && panel.properties.problem == nil && !showsYAML
            if shows, header == nil {
                let host = PropertiesHeaderHost(model: panel, typography: typography)
                host.onResize = { [weak textView] in
                    // After the layout pass that changed the size, which this can't start again.
                    DispatchQueue.main.async { textView?.layoutHeader() }
                }
                header = host
            }
            let wanted = shows ? header : nil
            // Putting the same view back would take it out of the window first, and its field would lose the keyboard.
            if textView.header !== wanted {
                textView.header = wanted
            }
        }

        /// Notion's hint on an empty page, while the note has nothing after its frontmatter. A card gets none.
        private func updateHint(in textView: LiveTextView) {
            let length = (textView.string as NSString).length
            let bodyStart = tracker.frontmatter.map { NSMaxRange($0.range) } ?? 0
            // The tracker rules out a long note first, so its text isn't copied on every edit.
            let isEmpty = bodyStart == length && Frontmatter.bodyIsEmpty(textView.string)
            textView.emptyHint = card == nil && isEmpty ? "Type / for commands" : nil
        }

        private var titleView: InlineTitleView?

        /// Shows `title` above the text, or takes the title away for nil. A card never has one.
        func updateTitle(_ title: InlineTitle?) {
            guard let textView else { return }
            guard let title, card == nil else {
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
                DispatchQueue.main.async { textView?.layoutHeader() }
            }
            titleView = view
            textView.titleView = view
            view.update(title, typography: typography)
        }

        /// Whether the text view is its window's first responder.
        private var hasKeyboard: Bool {
            guard let textView else { return false }
            return textView.window?.firstResponder === textView
        }

        /// Whether `syntax` hides now. As in Obsidian, the caret shows the syntax around it only while the text has
        /// the keyboard. A selection shows it either way, so a match Find selected reads as written.
        /// The frontmatter follows the vault's display setting instead of the caret: the panel stands for it unless
        /// the setting shows it as YAML or it can't be read, and it shows while a selection lies inside it, as after
        /// a search result there.
        private func isHidden(_ syntax: LivePreview.HiddenSyntax, for selection: NSRange, hasKeyboard: Bool) -> Bool {
            guard syntax.range.location == 0, syntax.foldsLines, syntax == tracker.frontmatter else {
                return (!hasKeyboard && selection.length == 0) || syntax.isHidden(for: selection)
            }
            guard panel.settings.display != .source, panel.properties.problem == nil else { return false }
            let end = NSMaxRange(syntax.range)
            return !(selection.location < end && NSMaxRange(selection) <= end)
        }

        /// Folds or shows the frontmatter again after the display setting changed, which no edit touched.
        func updateDisplay() {
            let display = panel.settings.display
            guard display != shownDisplay else { return }
            shownDisplay = display
            guard !isEditing, pendingEdit == nil, let textView, let storage = textView.textStorage,
                  let frontmatter = tracker.frontmatter, NSMaxRange(frontmatter.range) <= storage.length else {
                updateHeader()
                return
            }
            storage.beginEditing()
            storage.removeAttribute(.liveHidden, range: frontmatter.range)
            if isHidden(frontmatter, for: textView.selectedRange(), hasKeyboard: hasKeyboard) {
                storage.addAttribute(.liveHidden, value: LiveHidden.folded.rawValue, range: frontmatter.range)
            }
            storage.endEditing()
            updateHeader()
        }

        /// One undo step that rewrites the frontmatter block, keeping the caret where it was in the text.
        private func applyProperty(_ edit: PropertyEdit) {
            guard let textView else { return }
            let caret = textView.selectedRange().location
            guard let change = PropertyWriter.textEdit(for: edit, in: textView.string, caret: caret) else { return }
            skipsFrontmatterGuard = true
            apply(change)
            skipsFrontmatterGuard = false
            textView.undoManager?.setActionName(edit.undoName)
        }

        /// Edit › Add Property, and `---` typed at the start of the note.
        func addProperty() {
            panel.addProperty()
            updateHeader()
        }

        /// Where a caret put at `location` lands: past syntax that never shows and past any list, heading or quote
        /// marker, on the line's text.
        private func caretOnText(at location: Int) -> Int {
            tracker.snappedCaret(location, movingBackward: false) { _ in true }
        }

        /// Gives the keyboard to the text, at the start of the note's body.
        private func focusBody() {
            guard let textView else { return }
            textView.window?.makeFirstResponder(textView)
            let start = tracker.frontmatter.map { NSMaxRange($0.range) } ?? 0
            textView.setSelectedRange(NSRange(location: caretOnText(at: start), length: 0))
        }

        /// Up on the first line of the body goes to the last property you can type in, as in Obsidian. The first
        /// line as it shows, so Up on the second line of a long first paragraph still moves the caret.
        private func moveUpIntoPanel(from caret: Int) -> Bool {
            guard let textView, textView.header != nil, let layout = textView.layoutManager,
                  let target = panel.lastKeyboardFocus else { return false }
            let length = (textView.string as NSString).length
            func lineTop(_ location: Int) -> CGFloat {
                if location >= length, layout.extraLineFragmentTextContainer != nil {
                    return layout.extraLineFragmentRect.minY
                }
                let glyph = layout.glyphIndexForCharacter(at: min(location, max(length - 1, 0)))
                return layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minY
            }
            let bodyStart = tracker.frontmatter.map { NSMaxRange($0.range) } ?? 0
            guard lineTop(caret) <= lineTop(bodyStart) else { return false }
            panel.focusRequest = target
            return true
        }

        /// Shows `text` with the caret on the first line of content, past the frontmatter and any heading mark.
        func load(_ text: String) {
            guard let textView else { return }
            suggester.close()
            pagePreview.close()
            // The folds of the text going away, by line, which the new text gets back when its lines are the same.
            folds.save()
            textView.string = text
            attachments.textWasReplaced()
            // Undo steps from the old text point at ranges that no longer mean anything.
            textView.undoManager?.removeAllActions()
            restyle()
            folds.load()
            let start = tracker.frontmatter.map { NSMaxRange($0.range) } ?? 0
            let caret = folds.snappedCaret(caretOnText(at: start), movingBackward: false)
            textView.setSelectedRange(NSRange(location: caret, length: 0))
            updateHiddenSyntax()
        }

        // MARK: Text changes

        func textView(_ textView: NSTextView, shouldChangeTextIn range: NSRange, replacementString: String?) -> Bool {
            if !skipsFrontmatterGuard, let frontmatter = tracker.frontmatter,
               isHidden(frontmatter, for: textView.selectedRange(), hasKeyboard: hasKeyboard),
               EditingRules.cutsIntoFrontmatter(
                   range, blockEnd: NSMaxRange(frontmatter.range), afterSelectAll: (textView as? LiveTextView)?.hasSelectedAll == true
               ),
               textView.undoManager.map({ !$0.isUndoing && !$0.isRedoing }) ?? true {
                // The panel stands for the folded block. Its own edits change it, and typing replaces it only after
                // Select All, along with the rest of the note.
                NSSound.beep()
                return false
            }
            // A Format menu command, a paired keystroke or a table's grid makes its own edits, which the rules below
            // would take for plain typing.
            if (textView as? MarkdownTextView)?.isPerformingCommand == true || widgets.isApplyingWidgetEdit {
                isEditing = true
                return true
            }
            if range.length == 0, let typed = replacementString, panel.settings.display == .visible, card == nil,
               let edit = EditingRules.startsProperties(in: textView.string, at: range.location, typing: typed) {
                DispatchQueue.main.async { [weak self] in
                    self?.apply(edit)
                    self?.addProperty()
                }
                return false
            }
            if range.length == 0, let typed = replacementString, (textView as? LiveTextView)?.isSettingMarkedText != true,
               textView.undoManager.map({ !$0.isUndoing && !$0.isRedoing }) ?? true,
               let edit = widgets.tableSeparation(typing: typed, at: range.location, insertsTyped: true) {
                // Text typed on the blank line under a table goes on a line of its own, or it would be a row.
                let keystroke = (textView as? MarkdownTextView)?.keystroke
                DispatchQueue.main.async { [weak self] in
                    guard let textView = self?.textView else { return }
                    let caret = edit.caret ?? edit.range.location + (edit.replacement as NSString).length
                    // As with typing, the caret moves before the editor hears of the edit, so the `/` menu sees a `/`
                    // typed here even with text after it.
                    textView.asKeystroke(keystroke) {
                        textView.applyTyping(TextChange(edits: [edit], selection: NSRange(location: caret, length: 0)))
                    }
                }
                return false
            }
            if range.length == 0, let typed = replacementString,
               let edit = EditingRules.shortcut(in: textView.string, at: range.location, typing: typed) {
                // Applying another edit from inside this callback would re-enter the text system.
                DispatchQueue.main.async { [weak self] in self?.apply(edit) }
                return false
            }
            isEditing = true
            return true
        }

        func textDidChange(_ notification: Notification) {
            // Mid-composition text holds a half-typed accent; autosave shouldn't write it.
            guard let textView, !textView.hasMarkedText() else { return }
            text.wrappedValue = textView.string
            isComposing.wrappedValue = false
            pagePreview.close()
            restyle()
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
            appliedSelection = edit.map(appliedSelection)
            attachments.textDidChange(edit)
        }

        /// A card's typing undoes on a stack of its own. Nil, for a note, leaves the text view on the window's.
        func undoManager(for view: NSTextView) -> UndoManager? {
            card == nil ? nil : cardUndoManager
        }

        func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            if suggester.handle(selector) {
                return true
            }
            if selector == #selector(NSResponder.cancelOperation(_:)), pagePreview.close() {
                return true
            }
            if selector == #selector(NSResponder.cancelOperation(_:)), let card {
                card.onEnd(true)
                return true
            }
            let selection = textView.selectedRange()
            let isTab = selector == #selector(NSResponder.insertTab(_:)) || selector == #selector(NSResponder.insertBacktab(_:))
            if isTab, selection.length > 0 {
                return indentLines(in: selection, outdent: selector == #selector(NSResponder.insertBacktab(_:)))
            }
            guard selection.length == 0 else { return false }
            let caret = selection.location
            if selector == #selector(NSResponder.moveUp(_:)), moveUpIntoPanel(from: caret) {
                return true
            }

            let edit: TextEdit? = switch selector {
            case #selector(NSResponder.insertNewline(_:)): EditingRules.newline(in: textView.string, at: caret)
            case #selector(NSResponder.deleteBackward(_:)): markerRemoval(before: caret, in: textView.string)
            case #selector(NSResponder.insertTab(_:)): EditingRules.indent(in: textView.string, at: caret, outdent: false)
            case #selector(NSResponder.insertBacktab(_:)): EditingRules.indent(in: textView.string, at: caret, outdent: true)
            default: nil
            }
            guard let edit else {
                // A list item that can't nest swallows Tab instead of getting a tab character mid-line.
                return isTab && EditingRules.isListItem(in: textView.string, at: caret)
            }
            apply(edit)
            return true
        }

        /// Backspace at the start of a block's text turns the block into plain text, as in Notion (see
        /// `EditingRules.deleteBackward`). In code and tables a marker is text, so Backspace deletes one character.
        private func markerRemoval(before caret: Int, in text: String) -> TextEdit? {
            guard pendingEdit == nil, !tracker.isInsideCode(caret), !tracker.isInsideTable(caret) else { return nil }
            return EditingRules.deleteBackward(in: text, at: caret)
        }

        /// Tab and Shift-Tab over selected list items move them all as one Undo step. Items that can't move swallow
        /// the key, which would otherwise replace the selection with a tab.
        private func indentLines(in selection: NSRange, outdent: Bool) -> Bool {
            guard let textView, let edits = EditingRules.indentLines(in: textView.string, selection: selection, outdent: outdent) else { return false }
            if !edits.isEmpty {
                _ = textView.applyEdits(edits, to: textView.string, actionName: outdent ? "Outdent" : "Indent")
            }
            return true
        }

        /// Edits from outside the editor, like a link update after a rename (see `NoteTextEditor`). A property link's
        /// new name goes inside the folded frontmatter, so these skip the guard just as the panel's edits do.
        func apply(_ edits: [TextEdit], to base: String, actionName: String) -> Bool {
            skipsFrontmatterGuard = true
            defer { skipsFrontmatterGuard = false }
            return textView?.applyEdits(edits, to: base, actionName: actionName) ?? false
        }

        /// Text typed in a table cell reaches the note when the cell is left, or here, before a save.
        var hasPendingEdits: Bool {
            widgets.hasUncommittedTableText
        }

        func commitPendingEdits() {
            widgets.commitTableCells()
        }

        /// Goes through `shouldChangeText` and `didChangeText`, so the edit lands on the undo stack.
        func apply(_ edit: TextEdit) {
            guard let textView, textView.shouldChangeText(in: edit.range, replacementString: edit.replacement) else { return }
            textView.textStorage?.replaceCharacters(in: edit.range, with: edit.replacement)
            textView.didChangeText()
            if let caret = edit.caret {
                textView.setSelectedRange(NSRange(location: caret, length: 0))
            }
        }

        // MARK: Selection

        func textView(_ textView: NSTextView, willChangeSelectionFromCharacterRange old: NSRange, toCharacterRange new: NSRange) -> NSRange {
            if textView.undoManager?.isUndoing == true, !isEditing, pendingEdit == nil, let frontmatter = tracker.frontmatter,
               isHidden(frontmatter, for: old, hasKeyboard: appliedKeyboard), new.location < NSMaxRange(frontmatter.range),
               NSMaxRange(new) <= NSMaxRange(frontmatter.range) {
                // Undo selects the text it puts back. Inside folded frontmatter, as after a property edit, the selection
                // stays out of it, so the panel still stands for the block and typing can't replace it unseen.
                let end = NSMaxRange(frontmatter.range)
                return old.location >= end ? old : NSRange(location: caretOnText(at: end), length: 0)
            }
            if new.length > 0, !isEditing, pendingEdit == nil, let frontmatter = tracker.frontmatter, self.textView?.isSelectingAll != true,
               isHidden(frontmatter, for: old, hasKeyboard: appliedKeyboard) || isHidden(frontmatter, for: new, hasKeyboard: hasKeyboard) {
                // Folded frontmatter doesn't show as selected, so typing would replace it unseen. Only Select All
                // takes it, along with the whole note.
                let clamped = EditingRules.selectionOutsideFrontmatter(new, blockEnd: NSMaxRange(frontmatter.range))
                return clamped.length > 0 ? clamped : NSRange(location: caretOnText(at: clamped.location), length: 0)
            }
            guard new.length == 0, !isEditing, pendingEdit == nil else { return new }
            // A step left or right can go into a list, heading or quote marker, which then shows, as in Obsidian.
            // Clicks and up or down arrows land on the text past a marker they can't see. Only a step left goes back
            // to the line above.
            let isStep = old.length == 0 && self.textView?.isStepping == true
            let isStepBack = isStep && new.location < old.location
            var snapped = tracker.snappedCaret(new.location, movingBackward: isStepBack) { [appliedSelection, appliedKeyboard] syntax in
                !isStep && isHidden(syntax, for: appliedSelection, hasKeyboard: appliedKeyboard)
            }
            // Typing into folded frontmatter would change properties nobody sees.
            if let frontmatter = tracker.frontmatter, snapped < NSMaxRange(frontmatter.range),
               isHidden(frontmatter, for: old, hasKeyboard: appliedKeyboard) {
                snapped = caretOnText(at: NSMaxRange(frontmatter.range))
            }
            // Nor can it go into what a fold hides.
            snapped = folds.snappedCaret(snapped, movingBackward: new.location < old.location)
            return NSRange(location: snapped, length: 0)
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            // A selection made from elsewhere, like a match Find picked, opens the folds it's in.
            if let textView, !isEditing, pendingEdit == nil, folds.isInsideFolds(textView.selectedRange()) {
                folds.reveal(textView.selectedRange())
            }
            updateHiddenSyntax()
            if !isEditing, pendingEdit == nil {
                suggester.selectionDidChange(isInCode: tracker.isInsideCode)
            }
            if let textView {
                widgets.caretDidMove(to: textView.selectedRange())
            }
        }

        /// Insert Table, as in Obsidian's editor menu, and on a callout's first line its Callout Type.
        func textView(_ view: NSTextView, menu: NSMenu, for event: NSEvent, at charIndex: Int) -> NSMenu? {
            menu.addItem(.separator())
            if let textView, pendingEdit == nil, let storage = textView.textStorage,
               let calloutType = CalloutTypeMenu.item(
                   at: charIndex, blocks: tracker.blocks(in: NSRange(location: charIndex, length: 0)), in: storage.mutableString, for: textView
               ) {
                menu.addItem(calloutType)
            }
            menu.addItem(NSMenuItem(title: "Insert Table", action: #selector(LiveTextView.insertTable(_:)), keyEquivalent: ""))
            return menu
        }

        func textView(
            _ textView: NSTextView,
            shouldChangeTypingAttributes oldTypingAttributes: [String: Any],
            toAttributes newTypingAttributes: [NSAttributedString.Key: Any]
        ) -> [NSAttributedString.Key: Any] {
            var attributes = newTypingAttributes
            attributes[.liveHidden] = nil
            attributes[.liveWidget] = nil
            attributes[.link] = nil
            return attributes
        }

        func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
            guard let url = link as? URL else { return false }
            if let footnote = FootnoteLink(url: url) {
                show(footnote)
            } else if let noteLink = NoteLink(url: url) {
                onFollow(noteLink)
            } else {
                #if DEBUG
                if let open = EditorDriver.openWebLink {
                    open(url)
                    return true
                }
                #endif
                NSWorkspace.shared.open(url)
            }
            return true
        }

        // MARK: Styling

        /// Catches the analysis up with the edits since the last restyle and restyles only the blocks it
        /// re-analyzed, so a keystroke in a long note costs about what it costs in a short one.
        private func restyle() {
            isEditing = false
            guard let textView, let storage = textView.textStorage, let edit = pendingEdit else { return }
            pendingEdit = nil
            let range = tracker.update(storage.mutableString, after: edit)
            let changed = tracker.preview(in: range)
            let selection = textView.selectedRange()
            let hasKeyboard = hasKeyboard
            // Whether the frontmatter reads as properties decides whether it folds.
            readProperties()
            let reopened = folds.textDidChange(edit)

            storage.beginEditing()
            LiveStyles.apply(changed, resolver: resolver, typography: typography, to: storage, in: range)
            for syntax in changed.hidden where isHidden(syntax, for: selection, hasKeyboard: hasKeyboard) {
                storage.addAttribute(.liveHidden, value: LiveHidden(syntax).rawValue, range: syntax.range)
            }
            showHiddenSyntax(for: selection, hasKeyboard: hasKeyboard, outside: range, in: storage)
            LiveStyles.hangShownMarkers(changed.blocks, in: storage)
            folds.applyAttributes(in: range, to: storage)
            widgets.restyle(changed, in: range, after: edit, storage: storage)
            storage.endEditing()
            reopened.forEach(restoreSyntax(in:))
            // An edit from elsewhere, like Undo, can leave the caret where a fold hides it.
            folds.reveal(NSRange(location: textView.selectedRange().location, length: 0))
            updateHeader()
            colorLinks()
            if needsRestyleAll {
                restyleAll()
            }
        }

        /// Shows the syntax in `range` again as the caret has it, after a fold there opened, and puts back the folds
        /// still inside it.
        private func restoreSyntax(in range: NSRange) {
            guard !isEditing, pendingEdit == nil, let storage = textView?.textStorage else { return }
            let range = NSIntersectionRange(range, NSRange(location: 0, length: storage.length))
            guard range.length > 0 else { return }
            storage.beginEditing()
            storage.removeAttribute(.liveHidden, range: range)
            let preview = tracker.preview(in: range)
            for syntax in preview.hidden where isHidden(syntax, for: appliedSelection, hasKeyboard: appliedKeyboard) {
                let overlap = NSIntersectionRange(syntax.range, range)
                if overlap.length > 0 {
                    storage.addAttribute(.liveHidden, value: LiveHidden(syntax).rawValue, range: overlap)
                }
            }
            LiveStyles.hangShownMarkers(preview.blocks, in: storage)
            folds.applyAttributes(in: range, to: storage)
            storage.endEditing()
            widgets.setNeedsPositioning()
        }

        /// Takes the resolver from a new scan of the vault, and the note's path, which a rename or move changes. A file
        /// created, renamed or deleted can change whether a link anywhere in the note resolves, and a keystroke
        /// restyles only the blocks around it, so every link gets its color again here and every embed the new context.
        func update(_ resolver: LinkResolver, notePath: String) {
            guard !resolver.isSame(as: self.resolver) || notePath != widgets.context.notePath else { return }
            self.resolver = resolver
            panel.resolver = resolver
            widgets.context = BlockContext(resolver: resolver, notePath: notePath, vault: widgets.context.vault)
            linksNeedColor = true
            colorLinks()
        }

        /// Styles the text at a new font size. Before the first `load`, it only takes the size.
        func setTypography(_ typography: Typography) {
            guard typography != self.typography else { return }
            self.typography = typography
            layout?.typography = typography
            widgets.typography = typography
            header?.typography = typography
            restyleAll()
            // The panel's height follows the font size, and so does the room above the text.
            textView?.layoutHeader()
        }

        /// Styles the whole note from scratch and keeps the caret, the folds and the widgets, as after a font size
        /// change. During a composition, it waits until the composition ends.
        private func restyleAll() {
            guard let textView, let storage = textView.textStorage, storage.length > 0 else { return }
            guard !isEditing, pendingEdit == nil else {
                needsRestyleAll = true
                return
            }
            needsRestyleAll = false
            let whole = NSRange(location: 0, length: storage.length)
            let preview = tracker.preview
            let selection = textView.selectedRange()
            let hasKeyboard = hasKeyboard
            storage.beginEditing()
            LiveStyles.apply(preview, resolver: resolver, typography: typography, to: storage, in: whole)
            for syntax in preview.hidden where isHidden(syntax, for: selection, hasKeyboard: hasKeyboard) {
                storage.addAttribute(.liveHidden, value: LiveHidden(syntax).rawValue, range: syntax.range)
            }
            appliedSelection = selection
            appliedKeyboard = hasKeyboard
            LiveStyles.hangShownMarkers(preview.blocks, in: storage)
            folds.applyAttributes(in: whole, to: storage)
            widgets.restyle(preview, in: whole, after: nil, storage: storage)
            storage.endEditing()
            // Typed text takes the new font, as it would after the caret moves.
            textView.typingAttributes = storage.attributes(at: max(min(selection.location, storage.length) - 1, 0), effectiveRange: nil)
            updateHeader()
        }

        /// Colors every link for the current resolver, once the analysis has caught up with the text. It lags
        /// behind while an accent is being composed.
        private func colorLinks() {
            guard linksNeedColor, pendingEdit == nil, let storage = textView?.textStorage else { return }
            linksNeedColor = false
            let preview = tracker.preview
            storage.beginEditing()
            LiveStyles.applyLinks(preview.links, resolver: resolver, to: storage)
            // An embed's file can have appeared or gone too.
            widgets.restyle(preview, in: NSRange(location: 0, length: storage.length), after: nil, storage: storage)
            storage.endEditing()
        }

        /// Reveals the syntax around the caret and hides it again once the caret leaves or the text gives up the
        /// keyboard.
        private func updateHiddenSyntax() {
            guard !isEditing, pendingEdit == nil, let textView, let storage = textView.textStorage else { return }
            let selection = textView.selectedRange()
            let hasKeyboard = hasKeyboard
            guard selection != appliedSelection || hasKeyboard != appliedKeyboard else { return }
            storage.beginEditing()
            showHiddenSyntax(for: selection, hasKeyboard: hasKeyboard, outside: nil, in: storage)
            storage.endEditing()
            updateHeader()
            widgets.setNeedsPositioning()
        }

        /// Moves the `.liveHidden` attributes from `appliedSelection` to `selection`, outside `restyled`, which
        /// already has them. Only the syntax in the blocks either selection touches can change.
        private func showHiddenSyntax(for selection: NSRange, hasKeyboard: Bool, outside restyled: NSRange?, in storage: NSTextStorage) {
            defer {
                appliedSelection = selection
                appliedKeyboard = hasKeyboard
            }
            let candidates = tracker.preview(touching: [appliedSelection, selection]).hidden.filter { syntax in
                restyled.map { !NSLocationInRange(syntax.range.location, $0) } ?? true
            }
            let changed = candidates
                .filter { isHidden($0, for: appliedSelection, hasKeyboard: appliedKeyboard) != isHidden($0, for: selection, hasKeyboard: hasKeyboard) }
                .map(\.range)
            guard !changed.isEmpty else { return }

            for range in changed {
                storage.removeAttribute(.liveHidden, range: range)
            }
            // Hidden syntax can overlap, like a quote's `>` and the fence line it starts, so whatever stays hidden
            // over the cleared characters goes back on in order and the last one wins, as in a full restyle.
            for syntax in candidates where isHidden(syntax, for: selection, hasKeyboard: hasKeyboard) {
                for range in changed {
                    let overlap = NSIntersectionRange(syntax.range, range)
                    if overlap.length > 0 {
                        storage.addAttribute(.liveHidden, value: LiveHidden(syntax).rawValue, range: overlap)
                    }
                }
            }
            LiveStyles.hangShownMarkers(tracker.preview(touching: changed).blocks, in: storage)
            // A selection across a fold leaves it folded.
            for range in changed {
                folds.applyAttributes(in: range, to: storage)
            }
        }
    }
}

#if DEBUG
extension VisualEditor.Coordinator {
    /// Development only: styles a copy of the note from scratch, the way every keystroke used to, and describes the
    /// first character whose attributes differ from the editor's. Nil when they all match.
    func styleMismatch() -> String? {
        guard let textView, let storage = textView.textStorage else { return "no editor" }
        let copy = NSTextStorage(string: storage.string)
        let preview = LivePreview.analyze(storage.string)
        copy.beginEditing()
        LiveStyles.apply(preview, resolver: resolver, typography: typography, to: copy, in: NSRange(location: 0, length: copy.length))
        for syntax in preview.hidden where isHidden(syntax, for: textView.selectedRange(), hasKeyboard: hasKeyboard) {
            copy.addAttribute(.liveHidden, value: LiveHidden(syntax).rawValue, range: syntax.range)
        }
        LiveStyles.hangShownMarkers(preview.blocks, in: copy)
        folds.applyAttributes(in: NSRange(location: 0, length: copy.length), to: copy)
        widgets.addAnchors(for: preview.embeds, to: copy)
        copy.endEditing()

        var location = 0
        while location < storage.length {
            var mine = NSRange()
            var fresh = NSRange()
            let editor = storage.attributes(at: location, effectiveRange: &mine)
            let expected = copy.attributes(at: location, effectiveRange: &fresh)
            guard (editor as NSDictionary).isEqual(to: expected) else {
                let line = storage.mutableString.substring(with: storage.mutableString.lineRange(for: NSRange(location: location, length: 0)))
                return "at \(location) in \(line.debugDescription): \(editor) instead of \(expected)"
            }
            location = min(NSMaxRange(mine), NSMaxRange(fresh))
        }
        return nil
    }
}
#endif

/// Block-level looks on top of `MarkdownStyles`: list indents, done tasks, callout titles, code fonts, links.
private extension LinkResolver {
    /// Whether both share the same lookup tables. A new scan of the vault builds new ones, and comparing the
    /// references stays cheap, which matters because SwiftUI hands the resolver over on every keystroke.
    func isSame(as other: LinkResolver) -> Bool {
        withUnsafeBytes(of: self) { mine in
            withUnsafeBytes(of: other) { theirs in mine.elementsEqual(theirs) }
        }
    }
}

enum LiveStyles {
    nonisolated static func listIndent(_ typography: Typography) -> CGFloat {
        typography.scaled(26)
    }

    /// How far left of a quote's or callout's text the lists inside it start, so their bullets line up with it.
    static func listInsetInQuote(_ typography: Typography) -> CGFloat {
        typography.scaled(8)
    }

    /// Hangs the `- ` or `- [ ] ` of each list item in `blocks` left of its text while it shows around the caret, as
    /// Obsidian does, so the text stays put when the bullet turns back into Markdown. Runs once `.liveHidden` is set.
    /// A top-level task's `- [ ] ` is wider than the list indent, so its text still moves a few points right.
    static func hangShownMarkers(_ blocks: [LivePreview.Block], in storage: NSTextStorage) {
        for block in blocks {
            switch block.kind {
            case .bullet, .task: break
            default: continue
            }
            guard block.markerRange.length > 0, NSMaxRange(block.markerRange) <= storage.length,
                  let style = storage.attribute(.paragraphStyle, at: block.range.location, effectiveRange: nil) as? NSParagraphStyle
            else { continue }
            let shows = storage.attribute(.liveHidden, at: NSMaxRange(block.markerRange) - 1, effectiveRange: nil) == nil
            let indent = style.headIndent - (shows ? ceil(storage.attributedSubstring(from: block.markerRange).size().width) : 0)
            guard style.firstLineHeadIndent != indent, let hung = style.mutableCopy() as? NSMutableParagraphStyle else { continue }
            hung.firstLineHeadIndent = indent
            storage.addAttribute(.paragraphStyle, value: hung, range: block.range)
        }
    }

    /// Restyles `range`, which has to hold whole blocks: everything in `preview` falls inside it.
    static func apply(_ preview: LivePreview, resolver: LinkResolver, typography: Typography, to storage: NSTextStorage, in range: NSRange) {
        MarkdownStyles.apply(preview.styles, typography: typography, to: storage, in: range)
        let text = storage.mutableString
        let nesting = BlockNesting(preview.blocks, typography: typography)

        for (index, block) in preview.blocks.enumerated() {
            switch block.kind {
            case .bullet, .ordered, .task:
                let container = nesting.containers[index]
                let indent = listIndent(typography) * CGFloat(block.depth + 1) + (container.map { $0.textIndent - listInsetInQuote(typography) } ?? 0)
                setIndent(indent, on: block.range, in: storage, trailing: -(container?.textTrailing ?? 0), spacing: container?.isCallout == true ? typography.scaled(2) : 0)
                // The marker shows only around the caret, dimmed as Obsidian's list markers are. A number always shows.
                if block.kind != .ordered {
                    storage.addAttribute(.foregroundColor, value: NSColor.tertiaryLabelColor, range: block.markerRange)
                }
                if case .task(isDone: true) = block.kind {
                    let content = NSRange(location: NSMaxRange(block.markerRange), length: NSMaxRange(block.range) - NSMaxRange(block.markerRange))
                    storage.addAttributes([
                        .strikethroughStyle: NSUnderlineStyle.single.rawValue,
                        .foregroundColor: NSColor.secondaryLabelColor,
                    ], range: content)
                }
            case .quote:
                let frame = nesting.frames[index] ?? BlockNesting.Frame(isCallout: false, inside: nil, typography: typography)
                setIndent(frame.textIndent, on: block.range, in: storage, trailing: -frame.textTrailing)
                storage.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: block.range)
            case .callout(let kind, _):
                let frame = nesting.frames[index] ?? BlockNesting.Frame(isCallout: true, inside: nil, typography: typography)
                setIndent(frame.textIndent, on: block.range, in: storage, trailing: -frame.textTrailing, spacing: typography.scaled(2))
                storage.addAttribute(.foregroundColor, value: NSColor.labelColor, range: block.range)
                let titleLine = text.lineRange(for: NSRange(location: block.range.location, length: 0))
                storage.addAttributes([
                    .foregroundColor: CalloutAppearance(kind: kind).color,
                    .font: NSFont.systemFont(ofSize: typography.bodySize, weight: .semibold),
                ], range: titleLine)
            case .codeBlock(let language):
                setIndent(typography.scaled(16), on: block.range, in: storage, trailing: -typography.scaled(16))
                storage.addAttributes([.font: typography.codeFont, .backgroundColor: NSColor.clear], range: block.range)
                colorCode(of: block, language: language, in: storage)
            case .table:
                storage.addAttribute(.font, value: typography.codeFont, range: block.range)
            case .heading(let level):
                let paragraph = paragraphStyle(at: block.range.location, in: storage)
                paragraph.paragraphSpacingBefore = typography.scaled(level <= 2 ? 10 : 4)
                storage.addAttribute(.paragraphStyle, value: paragraph, range: block.range)
            case .rule, .frontmatter:
                break
            }
        }

        // A click on a tag searches the vault for it, as in reading view.
        for span in preview.styles where span.role == .tag && span.range.length > 1 {
            let name = text.substring(with: NSRange(location: span.range.location + 1, length: span.range.length - 1))
            if let url = NoteLink.tag(name).url {
                storage.addAttribute(.link, value: url, range: span.range)
            }
        }

        // A callout colors its whole block, so the comments in it get their own colors back. Styles list every
        // comment before any marker.
        var comments: [NSRange] = []
        for span in preview.styles {
            switch span.role {
            case .comment:
                comments.append(span.range)
                storage.addAttribute(.foregroundColor, value: MarkdownStyles.commentColor, range: span.range)
            case .marker where comments.contains(where: { NSLocationInRange(span.range.location, $0) }):
                storage.addAttribute(.foregroundColor, value: NSColor.tertiaryLabelColor, range: span.range)
            default:
                break
            }
        }
        applyLinks(preview.links, resolver: resolver, to: storage)
    }

    /// Colors the code between a fenced block's fences by its language.
    private static func colorCode(of block: LivePreview.Block, language: String?, in storage: NSTextStorage) {
        guard let code = block.fencedCode(in: storage.mutableString),
              let tokens = CodeHighlighter.shared.tokens(for: storage.mutableString.substring(with: code), language: language) else { return }
        for token in tokens {
            storage.addAttribute(.foregroundColor, value: token.color, range: NSRange(location: code.location + token.range.location, length: token.range.length))
        }
    }

    /// Links go on last, over the colors of the blocks they sit in.
    static func applyLinks(_ links: [LivePreview.Link], resolver: LinkResolver, to storage: NSTextStorage) {
        for link in links {
            let url: URL? = switch link.target {
            case .wiki(let wikiLink): NoteLink.wiki(wikiLink).url
            case .markdown(let destination): NoteLink.url(forMarkdownDestination: destination)
            case .footnote(let footnote): footnote.url
            }
            let color: NSColor = if case .footnote = link.target { .controlAccentColor } else { .linkColor }
            var attributes: [NSAttributedString.Key: Any] = [.foregroundColor: color]
            if let url { attributes[.link] = url }
            // `[[#Heading]]` points into this note, which is there.
            if case .wiki(let wikiLink) = link.target, !wikiLink.target.isEmpty, resolver.resolve(wikiLink) == nil {
                attributes[.foregroundColor] = MarkdownStyles.unresolvedLinkColor
            }
            storage.addAttributes(attributes, range: link.range)
        }
    }

    private static func setIndent(_ indent: CGFloat, on range: NSRange, in storage: NSTextStorage, trailing: CGFloat = 0, spacing: CGFloat = 0) {
        let paragraph = paragraphStyle(at: range.location, in: storage)
        paragraph.firstLineHeadIndent = indent
        paragraph.headIndent = indent
        paragraph.tailIndent = trailing
        paragraph.paragraphSpacing = spacing
        storage.addAttribute(.paragraphStyle, value: paragraph, range: range)
    }

    private static func paragraphStyle(at location: Int, in storage: NSTextStorage) -> NSMutableParagraphStyle {
        let existing = location < storage.length ? storage.attribute(.paragraphStyle, at: location, effectiveRange: nil) as? NSParagraphStyle : nil
        return (existing ?? NSParagraphStyle.default).mutableCopy() as! NSMutableParagraphStyle
    }
}

/// Hides syntax as zero-width glyphs, folds fence and frontmatter lines, and draws what the syntax
/// stood for: bullets, checkboxes, quote bars, callout and code backgrounds, horizontal rules.
nonisolated final class LiveLayoutManager: NSLayoutManager, NSLayoutManagerDelegate {
    var tracker: LivePreviewTracker?
    /// Runs when a pass of layout is done, so the editor's widgets can move with their text.
    var onLayout: (@MainActor () -> Void)?
    /// Line numbers and indentation guides.
    var gutter = GutterOptions()
    /// The vault's font size, for the text that has no font of its own.
    var typography = Typography()
    /// Where each line starts, for the line numbers, until the text changes.
    var cachedLineStarts: [Int]?

    override init() {
        super.init()
        delegate = self
    }

    override func processEditing(
        for textStorage: NSTextStorage,
        edited editMask: NSTextStorageEditActions,
        range newCharRange: NSRange,
        changeInLength delta: Int,
        invalidatedRange invalidatedCharRange: NSRange
    ) {
        if editMask.contains(.editedCharacters) {
            cachedLineStarts = nil
        }
        super.processEditing(for: textStorage, edited: editMask, range: newCharRange, changeInLength: delta, invalidatedRange: invalidatedCharRange)
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        delegate = self
    }

    // MARK: Hiding

    func layoutManager(
        _ layoutManager: NSLayoutManager,
        shouldGenerateGlyphs glyphs: UnsafePointer<CGGlyph>,
        properties: UnsafePointer<NSLayoutManager.GlyphProperty>,
        characterIndexes: UnsafePointer<Int>,
        font: NSFont,
        forGlyphRange glyphRange: NSRange
    ) -> Int {
        guard let storage = textStorage else { return 0 }
        let text = storage.mutableString
        var newProperties = Array(UnsafeBufferPointer(start: properties, count: glyphRange.length))
        var changed = false
        for index in 0..<glyphRange.length {
            let character = characterIndexes[index]
            // A hidden line break would stop ending its paragraph, and TextKit would run the next line
            // into it. Hidden lines keep their break and fold away in `shouldSetLineFragmentRect`.
            guard storage.attribute(.liveHidden, at: character, effectiveRange: nil) != nil,
                  !Self.isLineBreak(text.character(at: character)) else { continue }
            // Zero-width control glyphs, not null ones. TextKit skips null glyphs when it builds lines,
            // so a line made only of them (an empty `- ` at the end of the note) would get no line at all.
            newProperties[index] = .controlCharacter
            changed = true
        }
        guard changed else { return 0 }
        setGlyphs(glyphs, properties: newProperties, characterIndexes: characterIndexes, font: font, forGlyphRange: glyphRange)
        return glyphRange.length
    }

    func layoutManager(
        _ layoutManager: NSLayoutManager,
        shouldSetLineFragmentRect lineFragmentRect: UnsafeMutablePointer<NSRect>,
        lineFragmentUsedRect: UnsafeMutablePointer<NSRect>,
        baselineOffset: UnsafeMutablePointer<CGFloat>,
        in textContainer: NSTextContainer,
        forGlyphRange glyphRange: NSRange
    ) -> Bool {
        guard let storage = textStorage else { return false }
        let characters = characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)
        guard characters.length > 0 else { return false }

        var isFolded = true
        storage.enumerateAttribute(.liveHidden, in: characters) { value, _, stop in
            if (value as? Int) != LiveHidden.folded.rawValue {
                isFolded = false
                stop.pointee = true
            }
        }
        guard isFolded else {
            return fitWidgets(on: characters, lineFragmentRect: lineFragmentRect, lineFragmentUsedRect: lineFragmentUsedRect, baselineOffset: baselineOffset)
        }
        lineFragmentRect.pointee.size.height = 0
        lineFragmentUsedRect.pointee.size.height = 0
        baselineOffset.pointee = 0
        return true
    }

    func layoutManager(
        _ layoutManager: NSLayoutManager,
        shouldUse action: NSLayoutManager.ControlCharacterAction,
        forControlCharacterAt charIndex: Int
    ) -> NSLayoutManager.ControlCharacterAction {
        guard let storage = textStorage, storage.attribute(.liveHidden, at: charIndex, effectiveRange: nil) != nil,
              !Self.isLineBreak(storage.mutableString.character(at: charIndex)) else { return action }
        // An inline widget, the checkbox after a number and a link's ` › ` take their width at their first character.
        if checkboxSlot(at: charIndex) != nil || subpathSeparator(at: charIndex) != nil {
            return .whitespace
        }
        return widgetAnchor(at: charIndex)?.placement == .inline ? .whitespace : .zeroAdvancement
    }

    /// The room a numbered task's checkbox takes, at the first character of its hidden box.
    func checkboxSlot(at index: Int) -> NSRect? {
        guard let storage = textStorage, index < storage.length else { return nil }
        func isBox(_ index: Int) -> Bool {
            storage.attribute(.liveHidden, at: index, effectiveRange: nil) as? Int == LiveHidden.checkbox.rawValue
        }
        guard isBox(index), index == 0 || !isBox(index - 1) else { return nil }
        return NSRect(x: 0, y: 0, width: checkboxSlotWidth, height: 1)
    }

    /// The checkbox's side and the gap after it, as `markerRect` places it before the text.
    private var checkboxSlotWidth: CGFloat {
        markerSide + markerGap
    }

    /// A bullet's, checkbox's or callout icon's square, and the room between it and the text.
    private var markerSide: CGFloat { typography.scaled(16) }
    private var markerGap: CGFloat { typography.scaled(8) }

    /// The ` › ` drawn for the hidden `#` at `index`, in the link's font and color.
    func subpathSeparator(at index: Int) -> NSAttributedString? {
        guard let storage = textStorage, index < storage.length,
              storage.attribute(.liveHidden, at: index, effectiveRange: nil) as? Int == LiveHidden.subpathSeparator.rawValue
        else { return nil }
        let attributes = storage.attributes(at: index, effectiveRange: nil)
        return NSAttributedString(string: LinkSubpath.separator, attributes: [
            .font: attributes[.font] ?? typography.bodyFont,
            .foregroundColor: attributes[.foregroundColor] ?? NSColor.linkColor,
        ])
    }

    private func isHiddenGlyph(at glyph: Int) -> Bool {
        guard let storage = textStorage else { return false }
        return storage.attribute(.liveHidden, at: characterIndexForGlyph(at: glyph), effectiveRange: nil) != nil
    }

    private static func isLineBreak(_ character: unichar) -> Bool {
        character == 0x0A || character == 0x0D || character == 0x2028 || character == 0x2029
    }

    // MARK: Drawing

    override func drawBackground(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        super.drawBackground(forGlyphRange: glyphsToShow, at: origin)
        guard let container = textContainers.first else { return }

        let boxGlyphs = glyphsReachedByBoxes(around: glyphsToShow, in: container)
        let blocks = blocks(forGlyphRange: boxGlyphs)
        let nesting = BlockNesting(blocks, typography: typography)
        if gutter.showsIndentGuides {
            drawIndentGuides(for: blocks, glyphsToShow: glyphsToShow, at: origin)
        }
        for (index, block) in blocks.enumerated() {
            let glyphs = glyphRange(forCharacterRange: block.range, actualCharacterRange: nil)
            // A rule hides its whole line while the caret is away, so its frame starts at the hidden dashes.
            guard NSIntersectionRange(glyphs, boxGlyphs).length > 0,
                  let rect = bounds(of: glyphs, in: container, skippingHiddenStart: block.kind != .rule) else { continue }
            let frame = rect.offsetBy(dx: origin.x, dy: origin.y)

            switch block.kind {
            case .codeBlock:
                NSColor.quaternarySystemFill.setFill()
                NSBezierPath(roundedRect: frame.insetBy(dx: 0, dy: -6), xRadius: 8, yRadius: 8).fill()
            case .callout(let kind, _):
                let nested = nesting.frames[index]
                let box = NSRect(
                    x: frame.minX + (nested?.boxInset ?? 0), y: frame.minY,
                    width: frame.width - (nested?.boxInset ?? 0) - (nested?.boxTrailing ?? 0), height: frame.height
                )
                // A box inside another stays clear of the outer one's edges, above and below.
                let overhang: CGFloat = block.depth > 0 ? 4 : Self.boxOverhang
                CalloutAppearance(kind: kind).color.withAlphaComponent(0.1).setFill()
                NSBezierPath(roundedRect: box.insetBy(dx: 0, dy: -overhang), xRadius: 10, yRadius: 10).fill()
            case .quote:
                let x = frame.minX + (nesting.frames[index]?.boxInset ?? 0) + 4
                NSColor.controlAccentColor.setFill()
                NSBezierPath(roundedRect: NSRect(x: x, y: frame.minY, width: 3, height: frame.height), xRadius: 1.5, yRadius: 1.5).fill()
            case .rule:
                NSColor.separatorColor.setFill()
                NSRect(x: frame.minX, y: frame.midY, width: frame.width, height: 1).fill()
            default:
                break
            }
        }
    }

    override func drawGlyphs(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        super.drawGlyphs(forGlyphRange: glyphsToShow, at: origin)
        drawSubpathSeparators(forGlyphRange: glyphsToShow, at: origin)

        for block in blocks(forGlyphRange: glyphsToShow) {
            let glyphs = glyphRange(forCharacterRange: block.range, actualCharacterRange: nil)
            guard NSIntersectionRange(glyphs, glyphsToShow).length > 0 else { continue }
            // Nothing draws on a folded line. A code block's fence folds on its own, and its label goes by its lines.
            if case .codeBlock = block.kind {} else if isFolded(at: block.range.location) { continue }

            switch block.kind {
            case .bullet:
                guard drawsMarker(of: block), let rect = markerRect(for: block) else { continue }
                let side = typography.scaled(5)
                let dot = NSRect(x: rect.midX - side / 2, y: rect.midY - side / 2, width: side, height: side).offsetBy(dx: origin.x, dy: origin.y)
                NSColor.secondaryLabelColor.setFill()
                NSBezierPath(ovalIn: dot).fill()
            case .task(let isDone):
                guard drawsMarker(of: block), let rect = markerRect(for: block) else { continue }
                let symbol = isDone ? "checkmark.square.fill" : "square"
                let color = isDone ? NSColor.controlAccentColor : NSColor.secondaryLabelColor
                drawSymbol(symbol, color: color, in: rect.offsetBy(dx: origin.x, dy: origin.y))
            case .callout(let kind, _):
                guard let rect = markerRect(for: block) else { continue }
                let appearance = CalloutAppearance(kind: kind)
                let icon = rect.offsetBy(dx: origin.x, dy: origin.y)
                drawSymbol(appearance.symbol, color: appearance.color, in: icon)
                if let placeholder = calloutPlaceholder(for: block) {
                    placeholder.draw(at: NSPoint(x: icon.maxX + markerGap, y: icon.midY - placeholder.size().height / 2))
                }
            case .codeBlock(let language?):
                guard let container = textContainers.first,
                      let rect = bounds(of: glyphs, in: container) else { continue }
                let label = NSAttributedString(string: language, attributes: [
                    .font: NSFont.systemFont(ofSize: 11),
                    .foregroundColor: NSColor.tertiaryLabelColor,
                ])
                let size = label.size()
                label.draw(at: NSPoint(x: rect.maxX - size.width - 8 + origin.x, y: rect.minY - 2 + origin.y))
            default:
                break
            }
        }
    }

    private func drawSubpathSeparators(forGlyphRange glyphs: NSRange, at origin: NSPoint) {
        guard let storage = textStorage else { return }
        let characters = characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        storage.enumerateAttribute(.liveHidden, in: characters) { value, range, _ in
            guard value as? Int == LiveHidden.subpathSeparator.rawValue else { return }
            for index in range.location..<NSMaxRange(range) {
                guard let separator = subpathSeparator(at: index) else { continue }
                let glyph = glyphIndexForCharacter(at: index)
                let line = lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
                let baseline = location(forGlyphAt: glyph)
                // Without `.usesLineFragmentOrigin`, the rect's origin is where the baseline starts.
                let rect = NSRect(x: origin.x + line.minX + baseline.x, y: origin.y + line.minY + baseline.y, width: separator.size().width, height: 0)
                separator.draw(with: rect, options: [], context: nil)
            }
        }
    }

    /// How far past its lines a callout or code block box reaches, above and below.
    static let boxOverhang: CGFloat = 8

    /// `glyphs` and the lines within `boxOverhang` of them. A box overhangs into the lines next to it, so a redraw
    /// of just those lines has to paint it as well.
    private func glyphsReachedByBoxes(around glyphs: NSRange, in container: NSTextContainer) -> NSRange {
        guard glyphs.length > 0 else { return glyphs }
        let reach = boundingRect(forGlyphRange: glyphs, in: container).insetBy(dx: 0, dy: -Self.boxOverhang)
        return NSUnionRange(glyphs, glyphRange(forBoundingRect: reach, in: container))
    }

    /// The blocks that `glyphs` show part of, so a long note draws as fast as a short one.
    private func blocks(forGlyphRange glyphs: NSRange) -> [LivePreview.Block] {
        guard let tracker, let storage = textStorage else { return [] }
        let characters = characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        // Until the restyle after an edit, the analysis can describe a longer text.
        return tracker.blocks(in: characters).filter { NSMaxRange($0.range) <= storage.length }
    }

    /// Whether a list item's bullet or checkbox draws, which it does only while its marker hides. With the caret on
    /// the marker, the marker shows as written instead.
    func drawsMarker(of block: LivePreview.Block) -> Bool {
        guard let storage = textStorage, block.markerRange.length > 0 else { return false }
        let last = NSMaxRange(block.markerRange) - 1
        return last < storage.length && storage.attribute(.liveHidden, at: last, effectiveRange: nil) != nil
    }

    /// Where a bullet, checkbox or callout icon goes: a square in the indent, left of the first visible character.
    /// In text container coordinates, so clicks can be tested against it too.
    func markerRect(for block: LivePreview.Block) -> NSRect? {
        guard let storage = textStorage, storage.length > 0 else { return nil }
        // The content can open with more hidden syntax, like the `[[` of a link, so measure from the
        // first character that shows.
        var contentStart = min(NSMaxRange(block.markerRange), storage.length - 1)
        let lineEnd = min(NSMaxRange(block.range), storage.length)
        // A widget at the start of the line shows, so the marker goes before it.
        while contentStart < lineEnd - 1, storage.attribute(.liveHidden, at: contentStart, effectiveRange: nil) != nil,
              widgetAnchor(at: contentStart) == nil {
            contentStart += 1
        }
        let glyph = glyphIndexForCharacter(at: contentStart)
        guard glyph < numberOfGlyphs else { return nil }

        let line = lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        let font = storage.attribute(.font, at: contentStart, effectiveRange: nil) as? NSFont ?? typography.bodyFont
        let side = markerSide
        let x = line.minX + location(forGlyphAt: glyph).x - side - markerGap
        let y = line.minY + widgetGrowth(atGlyph: glyph, font: font) + (font.ascender - font.descender + font.leading) / 2 - side / 2 + 1
        return NSRect(x: x, y: y, width: side, height: side)
    }

    private func bounds(of glyphs: NSRange, in container: NSTextContainer, skippingHiddenStart: Bool = true) -> NSRect? {
        // Start from the first visible glyph, so hidden syntax at the start doesn't stretch the box.
        var start = glyphs.location
        while skippingHiddenStart, start < NSMaxRange(glyphs), isHiddenGlyph(at: start) {
            start += 1
        }
        guard start < NSMaxRange(glyphs) else { return nil }

        var union: NSRect?
        enumerateLineFragments(forGlyphRange: NSRange(location: start, length: NSMaxRange(glyphs) - start)) { rect, _, _, _, _ in
            guard rect.height > 0 else { return }
            union = union.map { $0.union(rect) } ?? rect
        }
        guard var union else { return nil }
        let insetLeft = container.lineFragmentPadding
        union.origin.x += insetLeft
        union.size.width -= insetLeft * 2
        return union
    }

    private func drawSymbol(_ name: String, color: NSColor, in rect: NSRect) {
        // Monochrome leaves the check in checkmark.square.fill cut out. A one-color palette paints it the square's color.
        let configuration = NSImage.SymbolConfiguration(pointSize: typography.scaled(14), weight: .regular)
            .applying(.init(paletteColors: [color]))
            .applying(.preferringMonochrome())
        guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(configuration) else { return }
        let size = image.size
        let target = NSRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2, width: size.width, height: size.height)
        image.draw(in: target, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }
}

/// Keeps lines at a readable width and turns clicks on a checkbox into a task toggle.
final class LiveTextView: MarkdownTextView {
    var onToggleTask: ((Int) -> Void)?
    /// Gets where the pointer is as it moves over the text, or nil once it leaves.
    var onHover: ((NSPoint?) -> Void)?
    /// Widens the margin, when the window leaves too little of one, so the line numbers fit in it.
    var showsLineNumbers = false {
        didSet {
            if showsLineNumbers != oldValue { layoutHeader() }
        }
    }
    var onCompositionStart: (() -> Void)?
    var onCompositionEnd: (() -> Void)?
    /// Runs when the text takes the keyboard or gives it up.
    var onKeyboardChange: (() -> Void)?
    /// Gets a composition's first text before it goes in.
    var onCompositionWillStart: ((String) -> Void)?
    /// Set while composed text goes in, which the delegate mustn't turn down or replace.
    private(set) var isSettingMarkedText = false
    /// Set while Left or Right moves the caret one character, the one move that can stop in a hidden list, heading
    /// or quote marker and show it.
    private(set) var isStepping = false
    /// Set while Select All runs. It's the one selection the delegate lets take folded frontmatter.
    private(set) var isSelectingAll = false
    /// Whether Select All made the selection, with no other selection or edit since. Only then may typing replace
    /// folded frontmatter.
    private(set) var hasSelectedAll = false
    /// Hears where the pointer is over the text and which modifier keys are down, or nil once it leaves, for page
    /// previews.
    var onPointerMove: ((NSPoint?, NSEvent.ModifierFlags) -> Void)?
    /// A click, a scroll or the text leaving its window, any of which closes a page preview.
    var onPointerInterrupt: (() -> Void)?
    private var pointerArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let pointerArea {
            removeTrackingArea(pointerArea)
        }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self)
        addTrackingArea(area)
        pointerArea = area
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        let point = convert(event.locationInWindow, from: nil)
        onHover?(point)
        onPointerMove?(point, event.modifierFlags)
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        if event.trackingArea === pointerArea {
            onHover?(nil)
            onPointerMove?(nil, event.modifierFlags)
        }
    }

    /// ⌘ going down or up with the pointer still.
    override func flagsChanged(with event: NSEvent) {
        super.flagsChanged(with: event)
        guard let window else { return }
        let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        onPointerMove?(visibleRect.contains(point) ? point : nil, event.modifierFlags)
    }

    override func scrollWheel(with event: NSEvent) {
        onPointerInterrupt?()
        super.scrollWheel(with: event)
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil {
            onPointerInterrupt?()
        }
        super.viewWillMove(toWindow: newWindow)
    }

    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        if became {
            onKeyboardChange?()
        }
        return became
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned {
            onKeyboardChange?()
        }
        return resigned
    }

    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        if !hasMarkedText(), replacementRange.location == NSNotFound {
            onCompositionWillStart?((string as? NSAttributedString)?.string ?? (string as? String) ?? "")
        }
        isSettingMarkedText = true
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        isSettingMarkedText = false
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

    override func moveLeft(_ sender: Any?) { step { super.moveLeft(sender) } }
    override func moveRight(_ sender: Any?) { step { super.moveRight(sender) } }
    override func moveBackward(_ sender: Any?) { step { super.moveBackward(sender) } }
    override func moveForward(_ sender: Any?) { step { super.moveForward(sender) } }

    private func step(_ move: () -> Void) {
        isStepping = true
        defer { isStepping = false }
        move()
    }

    override func selectAll(_ sender: Any?) {
        isSelectingAll = true
        defer { isSelectingAll = false }
        super.selectAll(sender)
        hasSelectedAll = true
    }

    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        hasSelectedAll = false
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
    }

    override func didChangeText() {
        hasSelectedAll = false
        super.didChangeText()
    }

    override func drawInsertionPoint(in rect: NSRect, color: NSColor, turnedOn flag: Bool) {
        super.drawInsertionPoint(in: insertionRect(fitting: rect), color: color, turnedOn: flag)
    }

    /// Hidden syntax, like a link's target, would show its misspelling mark as a stray dot.
    override func setSpellingState(_ value: Int, range charRange: NSRange) {
        if value != 0, let storage = textStorage, charRange.location < storage.length,
           storage.attribute(.liveHidden, at: charRange.location, effectiveRange: nil) != nil {
            return
        }
        super.setSpellingState(value, range: charRange)
    }

    /// Keeps lines `Typography.readableWidth` at most, Obsidian's Readable line length.
    var readableLineLength = true {
        didSet {
            if readableLineLength != oldValue { layoutHeader() }
        }
    }

    /// Margins that stay put, in place of the ones the readable line length gives, as a canvas card's editor keeps
    /// the card's own.
    var margins: NSSize? {
        didSet {
            if margins != oldValue { layoutHeader() }
        }
    }
    /// What line numbers add to the left of fixed margins.
    private static let lineNumberRoom: CGFloat = 40
    /// How far right of its inset the text sits, so line numbers widen only the left of fixed margins.
    private var containerShift: CGFloat = 0 {
        didSet {
            if containerShift != oldValue { needsDisplay = true }
        }
    }

    override var textContainerOrigin: NSPoint {
        let origin = super.textContainerOrigin
        return NSPoint(x: origin.x + containerShift, y: origin.y)
    }

    /// Sits above the first line and scrolls with the text.
    var header: NSView? {
        didSet {
            oldValue?.removeFromSuperview()
            if let header { addSubview(header) }
            layoutHeader()
        }
    }

    /// Gray text where the body's first line goes, while the note has no body.
    var emptyHint: String? {
        didSet {
            if emptyHint != oldValue { needsDisplay = true }
        }
    }

    /// The note's inline title, above the header.
    var titleView: InlineTitleView? {
        didSet {
            oldValue?.removeFromSuperview()
            if let titleView { addSubview(titleView) }
            layoutHeader()
        }
    }

    private static let topMargin: CGFloat = 28

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        layoutHeader()
    }

    /// The inset is the same at the top and the bottom, so the header's room also shows up as extra space
    /// after the last line. Harmless, and simpler than moving the text container by hand.
    func layoutHeader() {
        var side = max(Typography.sideInset(forWidth: bounds.width, readable: readableLineLength), showsLineNumbers ? 72 : 0)
        var shift: CGFloat = 0
        if let margins {
            let left = margins.width + (showsLineNumbers ? Self.lineNumberRoom : 0)
            side = (left + margins.width) / 2
            shift = left - side
        }
        containerShift = shift
        var top = margins?.height ?? Self.topMargin
        let padding = textContainer?.lineFragmentPadding ?? 0
        let width = max(bounds.width - 2 * (side + padding), 100)
        if let titleView {
            let height = titleView.height(forWidth: width)
            titleView.frame = NSRect(x: side + shift + padding, y: top, width: width, height: height)
            top += height + 16
        }
        var headerHeight: CGFloat = 0
        if let header {
            header.frame.size.width = width
            headerHeight = (header as? PropertiesHeaderHost)?.height(forWidth: width) ?? header.fittingSize.height
            header.frame = NSRect(x: side + shift + padding, y: top, width: width, height: headerHeight)
            headerHeight += 20
        }

        let inset = NSSize(width: side, height: top + headerHeight)
        if textContainerInset != inset {
            textContainerInset = inset
        }
    }

    /// Lays out the visible lines before drawing. The boxes and markers reach past the lines being redrawn, and
    /// lines laid out from inside `draw(_:)` ask for their redraw too late to get it.
    override func viewWillDraw() {
        if let layout = layoutManager, let container = textContainer, !visibleRect.isEmpty {
            let origin = textContainerOrigin
            let visible = visibleRect.offsetBy(dx: -origin.x, dy: -origin.y).insetBy(dx: 0, dy: -LiveLayoutManager.boxOverhang)
            layout.ensureLayout(forBoundingRect: visible, in: container)
        }
        super.viewWillDraw()
    }

    /// The line numbers sit in the margin, outside the text container, where a redraw of just the margin wouldn't
    /// reach them through the layout manager's own drawing. NSTextView leaves the context clipped to its text
    /// container after drawing, so the numbers draw once that clip is undone.
    override func draw(_ dirtyRect: NSRect) {
        NSGraphicsContext.saveGraphicsState()
        super.draw(dirtyRect)
        NSGraphicsContext.restoreGraphicsState()
        guard let layout = layoutManager as? LiveLayoutManager, let container = textContainer else { return }
        let origin = textContainerOrigin
        let band = NSRect(x: 0, y: dirtyRect.minY - origin.y, width: container.size.width, height: dirtyRect.height)
        let glyphs = layout.glyphRange(forBoundingRect: band, in: container)
        // Where the rect holds no text, like the room after the last line, NSTextView draws no background. A callout
        // or code block box next to it can still reach in.
        if glyphs.length == 0 {
            let near = layout.glyphRange(forBoundingRect: band.insetBy(dx: 0, dy: -LiveLayoutManager.boxOverhang), in: container)
            if near.length > 0 {
                layout.drawBackground(forGlyphRange: near, at: origin)
            }
        }
        if layout.gutter.showsLineNumbers {
            layout.drawLineNumbers(forGlyphRange: glyphs, at: origin)
        }
        if let emptyHint, layout.extraLineFragmentTextContainer != nil {
            let line = layout.extraLineFragmentRect
            let point = NSPoint(x: origin.x + line.minX + container.lineFragmentPadding, y: origin.y + line.minY)
            let font = typingAttributes[.font] as? NSFont ?? font ?? .systemFont(ofSize: NSFont.systemFontSize)
            (emptyHint as NSString).draw(at: point, withAttributes: [.font: font, .foregroundColor: NSColor.placeholderTextColor])
        }
    }

    /// A change to some lines redraws them, and with line numbers on, the margin beside them too.
    override func setNeedsDisplay(_ rect: NSRect, avoidAdditionalLayout flag: Bool) {
        let widened = showsLineNumbers ? NSRect(x: bounds.minX, y: rect.minY, width: bounds.width, height: rect.height) : rect
        super.setNeedsDisplay(widened, avoidAdditionalLayout: flag)
    }

    override func mouseDown(with event: NSEvent) {
        onPointerInterrupt?()
        let point = convert(event.locationInWindow, from: nil)
        let inContainer = NSPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)

        if let layout = layoutManager as? LiveLayoutManager, let tracker = layout.tracker, let container = textContainer {
            // Only the lines around the click can hold the checkbox under it.
            let band = NSRect(x: 0, y: inContainer.y - 20, width: container.size.width, height: 40)
            let characters = layout.characterRange(forGlyphRange: layout.glyphRange(forBoundingRect: band, in: container), actualGlyphRange: nil)
            for block in tracker.blocks(in: characters) where !layout.isFolded(at: block.range.location) {
                guard case .task = block.kind, layout.drawsMarker(of: block), let rect = layout.markerRect(for: block),
                      rect.insetBy(dx: -4, dy: -4).contains(inContainer) else { continue }
                onToggleTask?(block.range.location)
                return
            }
        }
        super.mouseDown(with: event)
    }

    /// Skips past hidden syntax a drop would cut in two, such as an embed's Markdown, and past a list item's marker,
    /// and keeps out of folds. Folded frontmatter takes no typing, so a drop above the first line goes under it.
    override func dropIndex(at point: NSPoint) -> Int? {
        guard var index = super.dropIndex(at: point), let storage = textStorage else { return nil }
        let tracker = (layoutManager as? LiveLayoutManager)?.tracker
        if let frontmatter = tracker?.frontmatter, index < NSMaxRange(frontmatter.range), frontmatter.range.location < storage.length,
           storage.attribute(.liveHidden, at: frontmatter.range.location, effectiveRange: nil) != nil {
            index = NSMaxRange(frontmatter.range)
        }
        var run = NSRange()
        while index > 0, index < storage.length,
              storage.attribute(.liveHidden, at: index - 1, effectiveRange: nil) != nil,
              storage.attribute(.liveHidden, at: index, effectiveRange: &run) != nil {
            index = NSMaxRange(run)
        }
        index = tracker?.snappedCaret(index, movingBackward: false, leaving: { _ in true }) ?? index
        return (delegate as? VisualEditor.Coordinator)?.folds.snappedCaret(index, movingBackward: false) ?? index
    }

    override var drawnTables: [LivePreview.TableSpan] {
        (delegate as? VisualEditor.Coordinator)?.widgets.drawnTables ?? []
    }

    override var foldedLines: [FoldRanges.Fold] {
        (delegate as? VisualEditor.Coordinator)?.folds.state.folds ?? []
    }

    override func refold(headersAt locations: [Int]) {
        (delegate as? VisualEditor.Coordinator)?.folds.fold(headersAt: locations)
    }

    override func restoreFolds(_ folds: [FoldRanges.Fold]) {
        (delegate as? VisualEditor.Coordinator)?.folds.restore(folds)
    }
}

/// Obsidian's callout types, with SF Symbols in place of its Lucide icons.
nonisolated struct CalloutAppearance {
    let color: NSColor
    let symbol: String

    init(kind: String) {
        switch kind {
        case "abstract", "summary", "tldr": (color, symbol) = (.systemCyan, "doc.text")
        case "info": (color, symbol) = (.systemBlue, "info.circle")
        case "todo": (color, symbol) = (.systemBlue, "checkmark.circle")
        case "tip", "hint", "important": (color, symbol) = (.systemCyan, "flame")
        case "success", "check", "done": (color, symbol) = (.systemGreen, "checkmark")
        case "question", "help", "faq": (color, symbol) = (.systemOrange, "questionmark.circle")
        case "warning", "caution", "attention": (color, symbol) = (.systemOrange, "exclamationmark.triangle")
        case "failure", "fail", "missing": (color, symbol) = (.systemRed, "xmark")
        case "danger", "error": (color, symbol) = (.systemRed, "bolt")
        case "bug": (color, symbol) = (.systemRed, "ladybug")
        case "example": (color, symbol) = (.systemPurple, "list.bullet")
        case "quote", "cite": (color, symbol) = (.systemGray, "quote.opening")
        default: (color, symbol) = (.systemBlue, "pencil")
        }
    }
}
