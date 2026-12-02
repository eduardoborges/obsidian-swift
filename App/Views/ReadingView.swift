import SwiftUI
import VaultKit

struct ReadingView: View {
    let note: NoteSession
    let vault: VaultModel
    let properties: PropertiesPanelModel
    let folding: NoteFolding
    /// The note's name above the text, when the vault shows it.
    var inlineTitle: InlineTitle?
    @Environment(\.undoManager) private var undoManager
    @State private var propertyWriter: ReadingPropertyWriter?
    @State private var foldsOnScreen = FoldLinesOnScreen()
    /// Where a click on a footnote reference, or on a footnote's back link, scrolls to.
    @State private var footnoteJump: FootnoteJump?
    @State private var finder = ReadingFinder()
    @Environment(\.typography) private var typography
    /// Where the view is in the note, for Back and Forward.
    @State private var place = ReadingPlace()
    @State private var scroller = Scroller()

    var body: some View {
        let (blocks, lines) = ReadingModel.blocksWithLines(for: note.text, strictLineBreaks: vault.config.strictLineBreaks)
        let marked = finder.marked(blocks)

        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if let inlineTitle {
                        // Leaving the title gives the keyboard back to the page, for scrolling with the arrow keys.
                        InlineTitleField(title: inlineTitle) { [vault, note] in vault.pendingFocus = note.item.path }
                    }
                    propertiesSection
                        .environment(\.propertyFindRanges, marked.properties)
                    BlockStack(blocks: marked.blocks, lines: lines, context: context, identifiesBlocks: true, place: place)
                        .environment(\.readingFolds, readingFolds)
                }
                    .background(FinderScrollViewAnchor(finder: finder))
                    .font(.system(size: typography.bodySize))
                    .frame(maxWidth: Typography.lineWidth(readable: vault.config.readableLineLength), alignment: .leading)
                    .padding(.horizontal, Typography.horizontalMargin)
                    .padding(.vertical, 28)
                    .frame(maxWidth: .infinity)
                    .overlayPreferenceValue(CurrentFindMatchKey.self) { match in
                        if let match {
                            CurrentFindMatch(finder: finder, match: match)
                        }
                    }
                    .environment(\.findChoice, finder.choices)
                    .textSelection(.enabled)
                    .environment(\.showsPagePreviews, true)
                    .coordinateSpace(.named(ReadingPlace.space))
            }
            .scrollsWithKeyboard(takingFocusFor: note.item.path, in: vault, scroller: scroller)
            .onScrollGeometryChange(for: ScrollGeometry.self, of: { $0 }) { _, geometry in
                place.scrolled(geometry)
            }
            // What's in sight, without what the toolbar and the find bar cover.
            .onScrollGeometryChange(for: CGRect.self) { geometry in
                let insets = geometry.contentInsets
                return CGRect(
                    x: geometry.visibleRect.minX + insets.leading, y: geometry.visibleRect.minY + insets.top,
                    width: geometry.visibleRect.width - insets.leading - insets.trailing,
                    height: geometry.visibleRect.height - insets.top - insets.bottom
                )
            } action: { _, visible in
                finder.visibleRect = visible
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                if finder.isShowing {
                    ReadingFindBar(finder: finder)
                }
            }
            .onAppear {
                scrollToPendingAnchor(with: proxy)
                scrollToPendingSelection(with: proxy)
            }
            .onChange(of: finder.scrollRequests) {
                scrollToCurrentMatch()
            }
            .onChange(of: vault.pendingSelection) {
                scrollToPendingSelection(with: proxy)
            }
            .onChange(of: footnoteJump) {
                if let footnoteJump {
                    scroll(to: footnoteJump, with: proxy)
                }
            }
            // A link to the note already open changes only the anchor.
            .onChange(of: vault.pendingAnchor) {
                scrollToPendingAnchor(with: proxy)
            }
        }
        .onChange(of: note.text, initial: true) {
            properties.properties = NoteProperties.read(note.text)
            propertyWriter?.noteTextDidChange()
            folding.keep(note.text)
            finder.noteDidChange()
        }
        // A file the note embeds changed, in this app or another.
        .onChange(of: vault.indexGeneration) {
            finder.noteDidChange()
        }
        // The vault's resolver changes with its files, so a link pill dims or lights up as its note goes or comes.
        .onChange(of: vault.tree, initial: true) {
            properties.resolver = vault.resolver
        }
        .onChange(of: vault.config.strictLineBreaks, initial: true) {
            place.strictLineBreaks = vault.config.strictLineBreaks
        }
        .onAppear {
            place.note = note
            note.placeSource = place
            // Edits here change the note's text, which saves itself like the editor's does.
            let writer = ReadingPropertyWriter(note: note, undoManager: undoManager)
            propertyWriter = writer
            #if DEBUG
            EditorDriver.readingWriter = writer
            #endif
            properties.write = { edit in writer.write(edit) }
            properties.follow = { [vault, note] link in vault.follow(link, from: note.item.path) }
            properties.leave = nil
            takeFoldCommands()
            takeFindCommands()
        }
        // The window's undo manager can come after the view appears, or change with the window.
        .onChange(of: undoManager) {
            propertyWriter?.undoManager = undoManager
        }
        .onDisappear {
            if note.placeSource === place {
                note.placeSource = nil
            }
            // The steps would change a note that isn't showing anymore.
            if let propertyWriter {
                undoManager?.removeAllActions(withTarget: propertyWriter)
            }
            // Like a section moved or a mention linked from a side pane.
            note.removeUndoSteps(from: undoManager)
            if vault.readingFinder === finder {
                vault.readingFinder = nil
            }
        }
        .focusedSceneValue(\.embeddedFiles, EmbeddedFiles(blocks: blocks, context: context))
        .environment(\.openURL, OpenURLAction { url in
            if let link = FootnoteLink(url: url) {
                footnoteJump = FootnoteJump(link, in: blocks)
                return .handled
            }
            guard let destination = NoteLink(url: url) else { return .systemAction }
            vault.follow(destination, from: note.item.path)
            return .handled
        })
    }

    /// What folds in the note, and what's folded.
    private var readingFolds: ReadingFolds {
        let text = note.text
        let foldable = folding.foldableLines(in: text, kinds: vault.foldKinds)
        let folded = folding.foldedLines(in: text, foldable: foldable)
        return ReadingFolds(foldable: foldable, folded: folded, onScreen: foldsOnScreen) { [folding] line in
            folding.setFoldedLines(folded.symmetricDifference([line]), foldable: foldable, in: text)
        }
    }

    /// View › Toggle Fold, Fold All Headings and Lists and Unfold All. With no caret to go by, Toggle Fold folds or
    /// unfolds the first line on screen that folds.
    private func takeFoldCommands() {
        #if DEBUG
        EditorDriver.foldsOnScreen = foldsOnScreen
        #endif
        folding.toggleFold = { [folding, note, vault, foldsOnScreen] in
            let foldable = folding.foldableLines(in: note.text, kinds: vault.foldKinds)
            guard let line = foldsOnScreen.lines.filter({ foldable[$0] != nil }).min() else {
                NSSound.beep()
                return
            }
            let folded = folding.foldedLines(in: note.text, foldable: foldable)
            folding.setFoldedLines(folded.symmetricDifference([line]), foldable: foldable, in: note.text)
        }
        folding.foldAll = { [folding, note, vault] in
            let foldable = folding.foldableLines(in: note.text, kinds: vault.foldKinds)
            let callouts = folding.foldedLines(in: note.text, foldable: foldable).filter { foldable[$0]?.isCallout == true }
            let headingsAndLists = foldable.filter { !$0.value.isCallout }.keys
            folding.setFoldedLines(callouts.union(headingsAndLists), foldable: foldable, in: note.text)
        }
        folding.unfoldAll = { [folding, note, vault] in
            folding.setFoldedLines([], foldable: folding.foldableLines(in: note.text, kinds: vault.foldKinds), in: note.text)
        }
    }

    /// Edit › Find, which finds in the note's blocks as this view shows them and opens the folds over a match.
    private func takeFindCommands() {
        vault.readingFinder = finder
        finder.blocks = { [note, vault] in
            ReadingModel.blocks(for: note.text, strictLineBreaks: vault.config.strictLineBreaks)
        }
        finder.notePath = note.item.path
        let reader = EmbeddedNoteReader()
        finder.embeddedNotes = { [vault] embed, notePath in
            reader.note(for: embed, in: notePath, vault: vault)
        }
        finder.reveal = { [note, vault, folding] match in
            guard let block = match.block else { return }
            Self.reveal(blockAt: block, foldedLines: match.folds, note: note, vault: vault, folding: folding)
        }
        finder.properties = { [properties] in
            guard properties.isVisible, properties.properties.problem == nil else { return [] }
            return properties.properties.properties.map { property in
                ReadingFind.ShownProperty(key: property.key, texts: properties.field(for: property).shownTexts)
            }
        }
        // Back to scrolling with the arrow keys.
        finder.didClose = { [vault, note] in
            vault.pendingFocus = note.item.path
        }
    }

    /// Unfolds the headings whose sections hide the top-level block at `index`. Returns whether any did, and then
    /// the block shows only once reading view has drawn again.
    private func reveal(blockAt index: Int) -> Bool {
        Self.reveal(blockAt: index, note: note, vault: vault, folding: folding)
    }

    /// Unfolds the headings whose sections hide the top-level block at `index`, and the list items and callouts on
    /// `foldedLines` that are folded. Returns whether any did.
    @discardableResult
    private static func reveal(blockAt index: Int, foldedLines: [Int] = [], note: NoteSession, vault: VaultModel, folding: NoteFolding) -> Bool {
        let (blocks, lines) = ReadingModel.blocksWithLines(for: note.text, strictLineBreaks: vault.config.strictLineBreaks)
        let foldable = folding.foldableLines(in: note.text, kinds: vault.foldKinds)
        let folded = folding.foldedLines(in: note.text, foldable: foldable)
        let hiding = Set(ReadingFolding.headings(hiding: index, in: blocks, lines: lines, folded: folded))
            .union(foldedLines.filter(folded.contains))
        guard !hiding.isEmpty else { return false }
        folding.setFoldedLines(folded.subtracting(hiding), foldable: foldable, in: note.text)
        return true
    }

    private var context: BlockContext {
        var context = BlockContext(resolver: vault.resolver, notePath: note.item.path, vault: vault)
        context.linksFootnotes = true
        if let propertyWriter {
            context.toggleTask = { line in propertyWriter.toggleTask(atLine: line) }
            context.setCalloutType = { type, line in propertyWriter.setCalloutType(type, onLine: line) }
            context.replaceCodeBlock = { language, line in
                CodeBlockWriter(id: [ObjectIdentifier(propertyWriter), language, line] as [AnyHashable]) { old, new, actionName in
                    propertyWriter.replaceCode(ofBlock: language, nearLine: line, from: old, to: new, actionName: actionName)
                }
            }
        }
        return context
    }

    /// The panel above the blocks, or the YAML itself when the vault shows properties as source.
    @ViewBuilder private var propertiesSection: some View {
        switch properties.settings.display {
        case .visible where properties.isVisible:
            PropertiesPanel(model: properties)
        case .source:
            if let frontmatter = Frontmatter.find(in: note.text) {
                CodeBlockView(language: "yaml", code: String(note.text[frontmatter.yamlRange]).trimmingCharacters(in: .newlines))
            }
        default:
            EmptyView()
        }
    }

    /// Scrolls to the top-level block that holds the heading or block the anchor names, which tells apart two
    /// headings with the same name. A heading inside a callout or list scrolls to that callout or list. Without
    /// an anchor the note shows from the top. An anchor from Back or Forward brings back its place instead.
    private func scrollToPendingAnchor(with proxy: ScrollViewProxy) {
        guard let anchor = vault.pendingAnchor, anchor.path == note.item.path else { return }
        vault.pendingAnchor = nil
        if let restored = anchor.place {
            place.restore(restored) { [scroller] y in scroller.scroll(toY: y) }
            return
        }
        let located = anchor.line.flatMap { AnchorLocator.locate(headingOnLine: $0, in: note.text) }
            ?? anchor.subpath.flatMap { AnchorLocator.locate($0, in: note.text) }
        let found = located.flatMap { ReadingModel.blockIndex(containingLine: $0.line, in: note.text) }
        if let found, reveal(blockAt: found) {
            Task {
                try? await Task.sleep(for: .milliseconds(50))
                proxy.scrollTo(BlockID(index: found), anchor: .top)
            }
        } else {
            proxy.scrollTo(BlockID(index: found ?? 0), anchor: .top)
        }
        if let located, found != nil {
            announce(located)
        }
        // A heading the locator can't match, but reading view shows with the same text, still counts.
        if found == nil, case .headings(let path)? = anchor.subpath, let heading = path.last {
            proxy.scrollTo(HeadingID(heading), anchor: .top)
        }
    }

    /// Tells VoiceOver where a link went, since scrolling leaves its cursor on the link. It reads the first line
    /// of the heading or block, without the heading's `#` marks or a block's `^id`.
    private func announce(_ anchor: AnchorLocator.Anchor) {
        let line = note.text[anchor.range].prefix { !$0.isNewline }
            .replacing(/^\s*#{1,6}\s+/, with: "")
            .replacing(/\s+\^[A-Za-z0-9-]+\s*$/, with: "")
            .trimmingCharacters(in: .whitespaces)
        guard !line.isEmpty else { return }
        AccessibilityNotification.Announcement("Scrolled to \(line)").post()
    }

    /// Scrolls to a footnote, or back to the block that refers to it, which a folded heading may hide. VoiceOver
    /// hears where it went, since its cursor stays on the link.
    private func scroll(to jump: FootnoteJump, with proxy: ScrollViewProxy) {
        let revealed = if case .block(let index) = jump.target { reveal(blockAt: index) } else { false }
        Task {
            if revealed {
                try? await Task.sleep(for: .milliseconds(50))
            }
            withAnimation {
                switch jump.target {
                case .footnote(let number): proxy.scrollTo(FootnoteID(number: number), anchor: .top)
                case .block(let index): proxy.scrollTo(BlockID(index: index), anchor: .center)
                }
            }
        }
        AccessibilityNotification.Announcement(jump.announcement).post()
    }

    /// Brings the find bar's current match to the middle of the view.
    private func scrollToCurrentMatch() {
        guard let target = finder.scrollTarget, let visible = finder.visibleRect else { return }
        withAnimation {
            scroller.scroll(toY: max(target.midY - visible.height / 2, 0))
        }
    }

    private func scrollToPendingSelection(with proxy: ScrollViewProxy) {
        guard let selection = vault.pendingSelection, selection.path == note.item.path else { return }
        vault.pendingSelection = nil
        guard let index = ReadingModel.blockIndex(containingLine: selection.line, in: note.text) else { return }
        guard reveal(blockAt: index) else {
            withAnimation {
                proxy.scrollTo(BlockID(index: index), anchor: .center)
            }
            return
        }
        Task {
            try? await Task.sleep(for: .milliseconds(50))
            withAnimation {
                proxy.scrollTo(BlockID(index: index), anchor: .center)
            }
        }
    }
}

/// Tells the finder where the find bar's current match is laid out in reading view's content.
private struct CurrentFindMatch: View {
    let finder: ReadingFinder
    let match: CurrentFindMatchKey.Match

    var body: some View {
        GeometryReader { proxy in
            let rect = proxy[match.bounds]
            Color.clear
                .onAppear { finder.currentMatchShows(at: rect, choice: match.choice) }
                .onChange(of: rect) { finder.currentMatchShows(at: rect, choice: match.choice) }
                .onChange(of: match.choice) { finder.currentMatchShows(at: rect, choice: match.choice) }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct BlockContext {
    let resolver: LinkResolver
    /// The note being read, which Markdown image paths are relative to.
    var notePath = ""
    /// Opens embedded files, and its index says when one changes on disk.
    var vault: VaultModel?
    /// Checks or unchecks the task on a zero-based line of the note at `notePath`. Set only where the blocks are that
    /// note's own, so a canvas card or a table cell shows its boxes without toggling them.
    var toggleTask: ((Int) -> Void)?
    /// Makes the callout on a zero-based line of that note one of a type, for its Callout Type menu. Set where
    /// `toggleTask` is.
    var setCalloutType: ((String, Int) -> Void)?
    /// Whether a footnote's number links to the footnote, and the footnote back to it. Only reading view scrolls to
    /// them, so in an embed, a page preview or a canvas card the numbers only show.
    var linksFootnotes = false
    /// Makes the writer for the code of a ```language block in this note, given the zero-based line the block starts on.
    /// Set where `toggleTask` is.
    var replaceCodeBlock: ((_ language: String, _ line: Int) -> CodeBlockWriter)?
    /// Writes new code into the block being drawn. Set for a ```base block whose note can take it, as in the note's own
    /// editor and reading view. Elsewhere, as in an embedded note or on a canvas card, it's `nil`.
    var codeBlockWriter: CodeBlockWriter?
}

/// Puts `new` in place of a code block's code in the note, if the block still holds `old`, as one Edit › Undo step named
/// `actionName`. Returns false when the block isn't there anymore.
struct CodeBlockWriter: Equatable {
    /// Tells two writers apart, so a view handed a new one takes it. Reading view's writer finds its block by the line it
    /// starts on, which changes when lines go in above it.
    let id: AnyHashable
    let write: (_ old: String, _ new: String, _ actionName: String) -> Bool

    func callAsFunction(_ old: String, _ new: String, _ actionName: String) -> Bool {
        write(old, new, actionName)
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.id == rhs.id
    }
}

/// Matches `[[Note#Heading]]` to a heading the way Obsidian does: by text, ignoring case.
struct HeadingID: Hashable {
    let key: String
    init(_ heading: String) {
        key = heading.precomposedStringWithCanonicalMapping.lowercased()
    }
}

/// Matches `[[Note#^id]]` to the block whose id it is, ignoring case like `HeadingID`.
struct BlockAnchorID: Hashable {
    let key: String
    init(_ id: String) {
        key = id.lowercased()
    }
}

/// A top-level block in reading view, by its index in `ReadingModel.blocks(for:)`.
nonisolated struct BlockID: Hashable, Sendable {
    let index: Int
}

/// A footnote in the list at the end of reading view, by its number.
struct FootnoteID: Hashable {
    let number: Int
}

/// A scroll to a footnote, from its reference, or back to the block that refers to it. Each click makes a new one, so
/// the same footnote can be shown twice in a row.
struct FootnoteJump: Equatable {
    enum Target: Equatable {
        case footnote(Int)
        case block(Int)
    }

    let target: Target
    /// What VoiceOver says once it's there.
    let announcement: String
    private let id = UUID()

    /// Reading view's links name the footnote by its number.
    init?(_ link: FootnoteLink, in blocks: [Block]) {
        guard let number = Int(link.label), case .footnotes(let footnotes)? = blocks.last,
              let footnote = footnotes.first(where: { $0.number == number }) else { return nil }
        switch link.destination {
        case .definition:
            target = .footnote(number)
            let text = footnote.blocks.compactMap { block in
                if case .paragraph(let runs) = block { runs.plainText } else { nil }
            }.joined(separator: " ")
            announcement = text.isEmpty ? "Footnote \(number)" : "Footnote \(number): \(text)"
        case .reference:
            guard let index = footnote.referenceBlock else { return nil }
            target = .block(index)
            announcement = "Back to reference \(number)"
        }
    }
}

struct BlockStack: View {
    let blocks: [Block]
    /// The line each block starts on, for the top level of a note, where its headings fold.
    var lines: [Int] = []
    let context: BlockContext
    var spacing: CGFloat = 14
    /// Tags each block with a `BlockID`, for the top level of a note.
    var identifiesBlocks = false
    /// Gets the top of each block, for the top level of a note in reading view.
    var place: ReadingPlace?
    @Environment(\.readingFolds) private var folds

    var body: some View {
        let hidden = folds.map { ReadingFolding.hiddenBlocks(blocks, lines: lines, folded: $0.folded) } ?? []
        VStack(alignment: .leading, spacing: spacing) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { index, block in
                let line = lines.indices.contains(index) ? lines[index] : nil
                if hidden.contains(index) {
                    EmptyView()
                } else if identifiesBlocks {
                    // On a background, so a heading inside keeps its own `HeadingID` to scroll to.
                    BlockView(block: block, isFirst: index == 0, line: line, context: context)
                        .background { Color.clear.id(BlockID(index: index)) }
                        .reportsTop(ofBlock: index, to: place)
                } else {
                    BlockView(block: block, isFirst: index == 0, line: line, context: context)
                }
            }
        }
    }
}

private struct BlockView: View {
    let block: Block
    let isFirst: Bool
    /// The line a top-level block starts on, which a heading folds by.
    var line: Int?
    let context: BlockContext
    /// A code block's view, like a base's table, can't go in a picture, so a still shows the code.
    @Environment(\.rendersStill) private var rendersStill
    @Environment(\.findRanges) private var findRanges
    @Environment(\.typography) private var typography

    var body: some View {
        switch block {
        case .heading(let level, let runs):
            inline(runs)
                .font(.system(size: typography.headingSize(level: level), weight: .bold))
                .environment(\.mathFontSize, typography.headingSize(level: level))
                .foregroundStyle(level >= 6 ? .secondary : .primary)
                .accessibilityAddTraits(.isHeader)
                .foldable(line: line, title: runs.plainText)
                .padding(.top, isFirst ? 0 : (level <= 2 ? 12 : 6))
                .id(HeadingID(runs.plainText))

        case .paragraph(let runs) where runs.isEmpty:
            // What's left of a line that held only `^id`, kept so the id has a place.
            Color.clear.frame(height: 0)

        case .paragraph(let runs):
            inline(runs)

        case .embed(let embed), .foundInEmbed(let embed, _, _):
            // One branch for both, so the embed keeps its state as matches come and go.
            EmbedView(embed: embed, context: context)
                .environment(\.embedFind, EmbedFind(block))

        case .list(let list):
            ListView(list: list, context: context)

        case .quote(let blocks):
            HStack(alignment: .top, spacing: 14) {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(.tint)
                    .frame(width: 3)
                BlockStack(blocks: blocks, context: context, spacing: 10)
                    .foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)

        case .callout(let callout):
            CalloutView(callout: callout, context: context)

        case .code(let language, let code):
            if !rendersStill, let language, let view = CodeBlockViews.registered[language] {
                view(code, codeContext(for: language))
            } else {
                CodeBlockView(language: language, code: code)
            }

        case .table(let table):
            TableView(table: table, context: context)

        case .rule:
            Divider().padding(.vertical, 6)

        case .html(let html):
            Text(AttributedString(html), marking: findRanges)
                .font(.system(size: typography.codeSize, design: .monospaced))
                .foregroundStyle(.secondary)
                .findRings(!findRanges.isEmpty)

        case .math(let tex):
            MathBlockView(tex: tex)

        case .footnotes(let footnotes):
            FootnotesView(footnotes: footnotes, context: context)

        case .details(let summary, let blocks, let isOpen):
            DetailsBlockView(summary: summary, blocks: blocks, isOpen: isOpen, context: context)

        case .anchored(let id, let block):
            // On a background, so a heading inside keeps its own `HeadingID` to scroll to.
            BlockView(block: block, isFirst: isFirst, line: line, context: context)
                .background { Color.clear.id(BlockAnchorID(id)) }

        case .found(let block, let ranges):
            BlockView(block: block, isFirst: isFirst, line: line, context: context)
                .environment(\.findRanges, ranges)
        }
    }

    /// The context a code block's view gets: the note's, plus a writer for the block's code when the block is at the top
    /// level of reading view, where its line is known.
    private func codeContext(for language: String) -> BlockContext {
        var context = context
        if let line { context.codeBlockWriter = context.replaceCodeBlock?(language, line) }
        return context
    }

    private func inline(_ runs: [InlineRun]) -> some View {
        InlineText(runs: runs, context: context)
    }
}

/// Tags a link's text with its target, so a view that lays out the text can find the links in it. The editor's tables
/// use it to follow a click on a link.
nonisolated struct InlineLinkMarker: TextAttribute {
    let url: URL
}

extension EnvironmentValues {
    /// Whether `InlineText` marks its links with `InlineLinkMarker`.
    @Entry var marksInlineLinks = false
}

struct InlineText: View {
    let runs: [InlineRun]
    let context: BlockContext
    @Environment(\.showsPagePreviews) private var showsPagePreviews
    @Environment(\.rendersStill) private var rendersStill
    @Environment(\.typography) private var typography
    @Environment(\.marksInlineLinks) private var marksLinks

    var body: some View {
        Group {
            if runs.contains(where: { context.imageLocation(for: $0) != nil || $0.isMath }) {
                InlineImageText(runs: runs, context: context)
            } else if showsPagePreviews, !rendersStill, context.vault?.showsPagePreviews == true,
                      let previewable = Self.previewable(runs, context: context, typography: typography) {
                PreviewableText(text: previewable.text, links: previewable.links, context: context)
            } else {
                Self.text(runs, context: context, typography: typography, marksLinks: marksLinks)
                    .lineSpacing(typography.lineSpacing)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .findRings(runs.hasFindMarks)
    }

    /// The runs as one `Text`, with the find bar's matches marked for `findRings` and, when `marksLinks` is set, an
    /// `InlineLinkMarker` on each link.
    static func text(_ runs: [InlineRun], context: BlockContext, typography: Typography, marksLinks: Bool = false) -> Text {
        guard runs.hasFindMarks || marksLinks else { return Text(attributed(runs, context: context, typography: typography)) }
        var pieces: [Text] = []
        var plain = AttributedString()
        for run in runs {
            let piece = attributed([run], context: context, typography: typography)
            let url = marksLinks ? piece.runs.first?.link : nil
            guard run.findMark != nil || url != nil else {
                plain += piece
                continue
            }
            pieces.append(Text(plain))
            plain = AttributedString()
            var text = Text(piece)
            if let url {
                text = text.customAttribute(InlineLinkMarker(url: url))
            }
            if let mark = run.findMark {
                text = text.findMatch(mark)
            }
            pieces.append(text)
        }
        pieces.append(Text(plain))
        return Text(joining: pieces)
    }

    /// Also used for the text around images in a line. Footnote marks, superscript and subscript are sized from
    /// `typography`.
    static func attributed(_ runs: [InlineRun], context: BlockContext, typography: Typography) -> AttributedString {
        runs.reduce(into: AttributedString()) { result, run in
            var piece = AttributedString(run.text)
            var intent: InlinePresentationIntent = []
            if run.style.contains(.bold) { intent.insert(.stronglyEmphasized) }
            if run.style.contains(.italic) { intent.insert(.emphasized) }
            if run.style.contains(.strikethrough) { intent.insert(.strikethrough) }

            switch run.kind {
            case .text, .lineBreak:
                break
            case .math:
                intent.insert(.code)
            case .code:
                intent.insert(.code)
                piece.backgroundColor = Color.secondary.opacity(0.14)
            case .link(let destination):
                piece.link = NoteLink.url(forMarkdownDestination: destination)
            case .wikiLink(let link):
                piece.link = NoteLink.wiki(link).url
                // `[[#Heading]]` points into this note, which is there.
                if !link.target.isEmpty, context.resolver.resolve(link) == nil {
                    piece.foregroundColor = Color.accentColor.opacity(0.55)
                }
            case .tag(let name):
                piece.foregroundColor = .purple
                piece.backgroundColor = Color.purple.opacity(0.12)
                piece.link = NoteLink.tag(name).url
            case .footnote(let mark):
                piece.font = .system(size: typography.bodySize * 0.72, weight: .medium)
                piece.baselineOffset = typography.bodySize * 0.4
                piece.foregroundColor = .accentColor
                if context.linksFootnotes {
                    piece.link = FootnoteLink(.definition, label: String(mark.number)).url
                }
            case .embed(let embed):
                // An embed the line can't show, as in a table cell, reads as a link to its file. A missing one
                // shows as the note writes it.
                if embed.remoteURL == nil, context.file(for: embed) == nil {
                    piece = AttributedString(embed.linkText)
                    piece.foregroundColor = Color.accentColor.opacity(0.55)
                }
                piece.link = context.linkURL(for: embed)
            }

            // The styles HTML tags give.
            if run.style.contains(.underline) { piece.underlineStyle = .single }
            if run.style.contains(.keyboard) {
                intent.insert(.code)
                piece.backgroundColor = Color.secondary.opacity(0.14)
            }
            if run.style.contains(.superscript) || run.style.contains(.subscript) {
                piece.font = .system(size: typography.bodySize * 0.75)
                piece.baselineOffset = typography.bodySize * (run.style.contains(.superscript) ? 0.35 : -0.2)
            }
            if let color = run.color { piece.foregroundColor = Color(color) }
            if let background = run.background { piece.backgroundColor = Color(background) }

            if !intent.isEmpty {
                piece.inlinePresentationIntent = intent
            }
            if let highlight = run.highlight, let color = MarkdownStyles.highlightColors[highlight] {
                piece.backgroundColor = Color(nsColor: color)
            }
            result += piece
        }
    }
}

private struct ListView: View {
    let list: ListBlock
    let context: BlockContext
    @Environment(\.readingFolds) private var folds

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(list.items.enumerated()), id: \.offset) { index, item in
                // A folded item shows its first line, and hides what's nested under it.
                let blocks = folds?.isFolded(item.line) == true ? Array(item.blocks.prefix(1)) : item.blocks
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    marker(for: item, number: list.start + index)
                        .frame(minWidth: 18, alignment: .trailing)
                    BlockStack(blocks: blocks, context: context, spacing: 6)
                        .strikethrough(item.isDone == true)
                        .foregroundStyle(item.isDone == true ? .secondary : .primary)
                }
                .foldable(line: item.line, title: firstLine(of: item))
                .background {
                    if let id = item.blockID {
                        Color.clear.id(BlockAnchorID(id))
                    }
                }
            }
        }
        .padding(.leading, 4)
    }

    @ViewBuilder
    private func marker(for item: ListBlock.Item, number: Int) -> some View {
        if let isDone = item.isDone {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if list.isOrdered {
                    numberLabel(number)
                }
                TaskBoxView(isDone: isDone, label: taskLabel(item), toggle: item.line.flatMap { line in context.toggleTask.map { toggle in { toggle(line) } } })
            }
        } else if list.isOrdered {
            numberLabel(number)
        } else {
            Text("•").foregroundStyle(.secondary)
        }
    }

    /// The task's text, which tells VoiceOver which box is which.
    private func taskLabel(_ item: ListBlock.Item) -> String {
        let text = firstLine(of: item)
        return text.isEmpty ? "Task" : text
    }

    private func firstLine(of item: ListBlock.Item) -> String {
        let runs: [InlineRun] = switch item.blocks.first {
        case .paragraph(let runs), .anchored(_, .paragraph(let runs)): runs
        default: []
        }
        return runs.plainText.trimmingCharacters(in: .whitespaces)
    }

    private func numberLabel(_ number: Int) -> some View {
        Text("\(number).").monospacedDigit().foregroundStyle(.secondary)
    }
}

/// A task's checkbox in reading view. A click toggles the task in the note, which saves itself as an edit does.
private struct TaskBoxView: View {
    let isDone: Bool
    let label: String
    /// Nil where the task can't be changed from here.
    let toggle: (() -> Void)?

    var body: some View {
        if let toggle {
            Button(action: toggle) { image }
                .buttonStyle(.plain)
                .help(isDone ? "Mark as not done" : "Mark as done")
                .accessibilityLabel(label)
                .accessibilityValue(isDone ? "Done" : "Not done")
                .accessibilityAddTraits(.isToggle)
        } else {
            image
                .accessibilityLabel(label)
                .accessibilityValue(isDone ? "Done" : "Not done")
        }
    }

    /// At least the 20-point square the HIG asks of a control, around a glyph that's smaller.
    private var image: some View {
        Image(systemName: isDone ? "checkmark.square.fill" : "square")
            .foregroundStyle(isDone ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
            .frame(minWidth: 20, minHeight: 20)
            .contentShape(.rect)
    }
}

private struct CalloutView: View {
    let callout: Callout
    let context: BlockContext
    @Environment(\.readingFolds) private var folds
    @Environment(\.typography) private var typography

    var body: some View {
        let style = CalloutStyle(kind: callout.kind)
        // Only a callout with `+` or `-` after its type folds.
        let foldable = callout.fold != nil && folds?.canFold(callout.line) == true
        let isFolded = foldable && folds?.isFolded(callout.line) == true

        VStack(alignment: .leading, spacing: 8) {
            Label {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    if callout.title.isEmpty {
                        Text(callout.kind.capitalized)
                    } else {
                        InlineText(runs: callout.title, context: context)
                    }
                    if foldable, let folds, let line = callout.line {
                        FoldChevron(line: line, isFolded: isFolded, title: title) { folds.toggle(line) }
                    }
                }
            } icon: {
                Image(systemName: style.symbol)
            }
            .font(.system(size: typography.bodySize, weight: .semibold))
            .foregroundStyle(style.color)
            .contextMenu {
                if let setType = context.setCalloutType, let line = callout.line {
                    Menu("Callout Type") {
                        ForEach(CalloutType.menu, id: \.self) { type in
                            Toggle(type.capitalized, isOn: Binding(get: { callout.kind == type }, set: { _ in setType(type, line) }))
                        }
                    }
                }
            }

            if !isFolded {
                BlockStack(blocks: callout.blocks, context: context, spacing: 8)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(style.color.opacity(0.1), in: .rect(cornerRadius: 10))
    }
}

private extension CalloutView {
    var title: String {
        callout.title.isEmpty ? callout.kind.capitalized : callout.title.plainText
    }
}

/// Obsidian's callout types, with SF Symbols in place of its Lucide icons.
private struct CalloutStyle {
    let color: Color
    let symbol: String

    init(kind: String) {
        switch kind {
        case "abstract", "summary", "tldr": (color, symbol) = (.cyan, "doc.text")
        case "info": (color, symbol) = (.blue, "info.circle")
        case "todo": (color, symbol) = (.blue, "checkmark.circle")
        case "tip", "hint", "important": (color, symbol) = (.cyan, "flame")
        case "success", "check", "done": (color, symbol) = (.green, "checkmark")
        case "question", "help", "faq": (color, symbol) = (.orange, "questionmark.circle")
        case "warning", "caution", "attention": (color, symbol) = (.orange, "exclamationmark.triangle")
        case "failure", "fail", "missing": (color, symbol) = (.red, "xmark")
        case "danger", "error": (color, symbol) = (.red, "bolt")
        case "bug": (color, symbol) = (.red, "ladybug")
        case "example": (color, symbol) = (.purple, "list.bullet")
        case "quote", "cite": (color, symbol) = (.gray, "quote.opening")
        default: (color, symbol) = (.blue, "pencil")
        }
    }
}

/// A code block, colored by its language, with a button that copies the code while the pointer is over it.
private struct CodeBlockView: View {
    let language: String?
    let code: String
    @Environment(\.rendersStill) private var rendersStill
    @Environment(\.findRanges) private var findRanges
    @Environment(\.typography) private var typography
    @State private var isHovering = false
    @State private var copied = false

    var body: some View {
        Group {
            // A picture can't draw what's in a scroll view.
            if rendersStill {
                codeText
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal) {
                        codeText.environment(\.sidewaysFindScroll, proxy)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 10))
        .overlay(alignment: .topTrailing) {
            if isHovering, !rendersStill {
                Button(action: copy) {
                    Label(copied ? "Copied" : "Copy Code", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .labelStyle(.iconOnly)
                }
                .buttonStyle(.glass)
                .controlSize(.small)
                .help("Copy Code")
                .padding(6)
            } else if let language {
                Text(language)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .padding(8)
            }
        }
        .onHover { isHovering = $0 }
        .contextMenu {
            Button("Copy Code", systemImage: "doc.on.doc", action: copy)
        }
        .accessibilityAction(named: "Copy Code", copy)
    }

    private var codeText: some View {
        Text(CodeHighlighter.shared.attributed(code, language: language), marking: findRanges)
            .font(.system(size: typography.codeSize, design: .monospaced))
            .lineSpacing(3)
            .findRings(!findRanges.isEmpty)
            .padding(14)
    }

    private func copy() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(code, forType: .string)
        // The button that shows it isn't there for VoiceOver's action or the context menu.
        AccessibilityNotification.Announcement("Code copied").post()
        copied = true
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            copied = false
        }
    }
}

private struct TableView: View {
    let table: TableBlock
    let context: BlockContext
    @Environment(\.rendersStill) private var rendersStill

    var body: some View {
        if rendersStill {
            grid
        } else {
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    grid.environment(\.sidewaysFindScroll, proxy)
                }
                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            }
        }
    }

    private var grid: some View {
        Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
            GridRow {
                ForEach(Array(table.header.enumerated()), id: \.offset) { column, runs in
                    cell(runs, column: column)
                        .fontWeight(.semibold)
                        .background(.quaternary.opacity(0.5))
                }
            }
            ForEach(Array(table.rows.enumerated()), id: \.offset) { _, row in
                Divider()
                GridRow {
                    ForEach(Array(row.enumerated()), id: \.offset) { column, runs in
                        cell(runs, column: column)
                    }
                }
            }
        }
        .fixedSize(horizontal: true, vertical: false)
        .environment(\.inlineImageWidthLimit, Typography.readableWidth / 2)
        .clipShape(.rect(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.separator))
    }

    private func cell(_ runs: [InlineRun], column: Int) -> some View {
        InlineText(runs: runs, context: context)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: alignment(of: column))
    }

    private func alignment(of column: Int) -> Alignment {
        switch table.alignments.indices.contains(column) ? table.alignments[column] : .leading {
        case .leading: .leading
        case .center: .center
        case .trailing: .trailing
        }
    }
}

/// The note's footnotes under a rule, each with a link back to where the note first refers to it.
private struct FootnotesView: View {
    let footnotes: [Footnote]
    let context: BlockContext
    @Environment(\.openURL) private var openURL
    @Environment(\.typography) private var typography

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider().padding(.vertical, 6)
            ForEach(footnotes, id: \.number) { footnote in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(footnote.number).")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 18, alignment: .trailing)
                    BlockStack(blocks: footnote.blocks, context: context, spacing: 6)
                    if context.linksFootnotes, footnote.referenceBlock != nil,
                       let url = FootnoteLink(.reference, label: String(footnote.number)).url {
                        Button {
                            openURL(url)
                        } label: {
                            // At least the 20-point square the HIG asks of a control.
                            Image(systemName: "arrow.uturn.backward")
                                .frame(minWidth: 20, minHeight: 20)
                                .contentShape(.rect)
                        }
                        .buttonStyle(.borderless)
                        .help("Back to Reference")
                        .accessibilityLabel("Back to reference \(footnote.number)")
                    }
                }
                .background {
                    if context.linksFootnotes {
                        Color.clear.id(FootnoteID(number: footnote.number))
                    }
                }
            }
        }
        .font(.system(size: typography.scaled(14)))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Footnotes")
    }
}

private struct EmbedView: View {
    let embed: Embed
    let context: BlockContext

    var body: some View {
        // An embedded note's lines aren't this note's, so nothing in it folds.
        EmbedRouter(embed: embed, context: context)
            .environment(\.readingFolds, nil)
    }
}
