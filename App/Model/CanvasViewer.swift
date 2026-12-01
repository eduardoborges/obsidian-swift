import AppKit
import Observation
import SwiftUI
import VaultKit

/// A canvas on screen: its file, the part of the board that shows, the selection and the link cards that show
/// their page. Edits go through `CanvasViewer+Editing`.
@Observable
final class CanvasViewer {
    /// What the board draws at the current viewport, with the cards that show their content.
    struct Visible {
        var groups: [CanvasNode] = []
        /// Bottom first, with the selected card last so it's drawn on top, as Obsidian does.
        var cards: [CanvasNode] = []
        var edges: [CanvasScene.Edge] = []
        /// `false` draws the cards as plain shapes, when they're too small to read or too many to lay out.
        var showsContent = true

        /// The edges without the ones whose id another took first, for views that need unique ids.
        var uniqueEdges: [CanvasScene.Edge] {
            var seen: Set<String> = []
            return edges.filter { seen.insert($0.id).inserted }
        }
    }

    let document: CanvasDocument
    @ObservationIgnored private(set) weak var vault: VaultModel?
    private(set) var scene: CanvasScene?
    var viewport = CanvasViewport() {
        didSet {
            Self.viewports[document.item.url] = viewport
            updateZoomLimits()
        }
    }
    /// Whether Zoom In and Zoom Out have room left.
    private(set) var canZoomIn = true
    private(set) var canZoomOut = true
    /// The board's size in points, zero until it's laid out.
    private(set) var size: CGSize = .zero
    /// The selected cards and groups. A selected card scrolls, and Zoom to Selection frames the selection.
    var selectedNodes: Set<String> = [] {
        didSet {
            if let cardScroll, !selectedNodes.contains(cardScroll.card) { self.cardScroll = nil }
        }
    }
    /// The block of a text card that `focus(card:line:)` scrolled to, kept while the card is selected.
    private(set) var cardScroll: CardScroll?
    /// The selected connections.
    var selectedEdges: Set<String> = []
    /// Link cards that show their page instead of its title.
    private(set) var liveLinks: Set<String> = []
    /// Goes up when a click on the board should give it the keyboard.
    private(set) var focusRequests = 0
    /// Whether the board itself has the keyboard. Space, ⇧1 and ⇧2 belong to the board only then, so a focused
    /// button or the sidebar keeps its keys while the pointer rests on the board.
    @ObservationIgnored var boardHasFocus = false
    /// Whether the list of what the app couldn't read in the file is open.
    var showsProblems = false
    /// Where the floating controls sit on the board, so a click or scroll there doesn't reach the canvas.
    @ObservationIgnored var controlsFrame: CGRect = .zero
    /// Cards on screen whose text is taller than the card. Only these keep the scroll for themselves.
    @ObservationIgnored private var overflowingCards: Set<String> = []

    // MARK: Editing state, which `CanvasViewer+Editing` works with

    /// The window's undo manager, handed over by `CanvasView`. Every change to the canvas goes on its stack.
    @ObservationIgnored weak var undoManager: UndoManager?
    /// What's being edited in place: a card's text, a connection's label or a group's name.
    var editing: CanvasEditTarget?
    /// The note editor over the text card being edited, which may hold text in a table cell the card doesn't have yet.
    @ObservationIgnored weak var cardEditor: NoteTextEditor?
    /// Where the double-click that began editing a text card landed, in view points, so the caret goes there.
    @ObservationIgnored var caretPoint: CGPoint?
    /// The text of a label or group name being edited, which only reaches the canvas when the edit ends.
    var labelDraft = ""
    /// The canvas as it was when an edit in place began, so the whole edit takes one step to undo.
    @ObservationIgnored var canvasBeforeEditing: CanvasFile?
    /// What the drag in progress does.
    @ObservationIgnored var gesture: CanvasGesture?
    /// The selection box being dragged, in canvas units.
    var marquee: CGRect?
    /// Where a dragged or resized card lines up with others.
    var guides: [CanvasSnapping.Guide] = []
    /// A connection being dragged out of a card.
    var pendingConnection: CanvasPendingConnection?
    /// The card or group under the pointer, which shows its connection handles.
    var hovered: String?
    /// The sheet that adds or picks a file, a page or a name.
    var sheet: CanvasSheet?
    /// Where the bar that adds cards sits on the board, so a click there doesn't reach the canvas.
    @ObservationIgnored var toolbarFrame: CGRect = .zero
    /// The pasted picture being saved before its card goes in, which the debug driver waits for.
    @ObservationIgnored var pictureImport: Task<Void, Never>?
    /// Canvas › Read-Only, kept for each canvas between launches. Turning it on ends an edit in place and drops
    /// the steps Undo and Redo could take, since running them would change the canvas and save it.
    var isReadOnly = false {
        didSet {
            CanvasSettings.setReadOnly(isReadOnly, for: document.item.url)
            if isReadOnly, !oldValue {
                endEditing()
                undoManager?.removeAllActions(withTarget: self)
            }
        }
    }
    /// Canvas › Snap to Grid and Snap to Objects, kept for every canvas between launches.
    var snapsToGrid = CanvasSettings.snapsToGrid {
        didSet { CanvasSettings.snapsToGrid = snapsToGrid }
    }
    var snapsToObjects = CanvasSettings.snapsToObjects {
        didSet { CanvasSettings.snapsToObjects = snapsToObjects }
    }

    @ObservationIgnored private var hasPlacedViewport = false
    /// A card `focus(card:line:)` waits to move into view until the board has its size.
    @ObservationIgnored private var pendingFocus: (card: String, line: Int?)?
    @ObservationIgnored private var animation: Task<Void, Never>?
    /// Text cards' Markdown already parsed, by its text, so a card that scrolls back into view doesn't parse it
    /// again. The file sets these texts, so they last until it reloads.
    @ObservationIgnored private var parsedText: [String: [Block]] = [:]
    /// What each note card shows, keyed by the note's path and the card's subpath, with the text it came from. A note
    /// that changes while the canvas is open replaces its entries instead of adding one per version.
    @ObservationIgnored private var parsedNotes: [NotePart: (text: String, card: CanvasNoteCard)] = [:]
    /// The Strict line breaks setting both caches were parsed with.
    @ObservationIgnored private var parsedWithStrictLineBreaks = false
    /// Where each canvas was last left in this session, so switching away and back keeps the place.
    private static var viewports: [URL: CanvasViewport] = [:]

    /// Room around the cards for Zoom to Fit and Zoom to Selection.
    static let fitPadding: CGFloat = 48
    /// Cards this far off screen, in points, are laid out already, so they don't pop in during a pan.
    private static let cullingMargin: CGFloat = 160

    var item: VaultItem { document.item }

    /// The one selected card or group, when the selection is just that. Setting it selects only that node.
    var selection: String? {
        get { selectedNodes.count == 1 && selectedEdges.isEmpty ? selectedNodes.first : nil }
        set {
            selectedNodes = newValue.map { [$0] } ?? []
            selectedEdges = []
        }
    }

    var hasSelection: Bool {
        !selectedNodes.isEmpty || !selectedEdges.isEmpty
    }

    init(item: VaultItem, vault: VaultModel) {
        document = CanvasDocument(item: item)
        self.vault = vault
        scene = document.canvas.map(CanvasScene.init)
        isReadOnly = CanvasSettings.isReadOnly(item.url)
        document.onSave = { [weak vault] in vault?.didWriteFile() }
        if let saved = Self.viewports[item.url] {
            viewport = saved
            hasPlacedViewport = true
        }
        // The initializer's assignment skips `didSet`.
        updateZoomLimits()
    }

    /// Sets the limits only when they change, so the menu bar, which reads them, isn't rebuilt at every step of
    /// a pan.
    private func updateZoomLimits() {
        let zoomsIn = viewport.zoom < CanvasViewport.maximumZoom
        let zoomsOut = viewport.zoom > CanvasViewport.minimumZoom
        if canZoomIn != zoomsIn { canZoomIn = zoomsIn }
        if canZoomOut != zoomsOut { canZoomOut = zoomsOut }
    }

    /// Reads the file again after a change on disk. The board keeps its place, and a selection or a loaded
    /// page stays while its card is still there. Undo forgets the steps made before: they'd write the canvas
    /// as it was here over the change.
    func reload() {
        guard document.load() else { return }
        parsedText = [:]
        didReplaceCanvas()
    }

    /// Draws the document's canvas again, after an edit or a load, and lets go of what's no longer in it.
    func refreshScene() {
        scene = document.canvas.map(CanvasScene.init)
        guard let scene else { return }
        let nodeIDs = Set(scene.canvas.nodes.map(\.id))
        let edgeIDs = Set(scene.canvas.edges.map(\.id))
        if !selectedNodes.isSubset(of: nodeIDs) { selectedNodes.formIntersection(nodeIDs) }
        if !selectedEdges.isSubset(of: edgeIDs) { selectedEdges.formIntersection(edgeIDs) }
        if !liveLinks.isSubset(of: nodeIDs) { liveLinks.formIntersection(nodeIDs) }
    }

    func setSize(_ newSize: CGSize) {
        guard newSize != size else { return }
        size = newSize
        // A canvas opens fitted to its cards, as in Obsidian.
        if !hasPlacedViewport, newSize.width > 0, newSize.height > 0 {
            hasPlacedViewport = true
            viewport = fitViewport ?? CanvasViewport()
        }
        if let pending = pendingFocus, newSize.width > 0, newSize.height > 0 {
            pendingFocus = nil
            focus(card: pending.card, line: pending.line)
        }
    }

    var visible: Visible {
        guard let scene, size.width > 0, size.height > 0 else { return Visible() }
        let rect = viewport.visibleRect(in: size, margin: Self.cullingMargin)
        // A node whose id another one took first isn't drawn twice: views need unique ids.
        var seen: Set<String> = []
        let nodes = scene.nodes(in: rect).filter { seen.insert($0.id).inserted }
        var visible = Visible(groups: nodes.filter(\.isGroup), cards: nodes.filter { !$0.isGroup }, edges: scene.edges(in: rect))
        visible.showsContent = viewport.showsCardContent(visibleCards: visible.cards.count)
        if visible.showsContent {
            // A loaded page off screen stays loaded, rather than starting over when it scrolls back in.
            visible.cards += liveLinks.compactMap { id in seen.contains(id) ? nil : scene.node(withID: id) }
        }
        if !selectedNodes.isEmpty {
            // Stable, so selected cards keep their order among themselves.
            let (selected, others) = visible.cards.reduce(into: ([CanvasNode](), [CanvasNode]())) { parts, card in
                if selectedNodes.contains(card.id) { parts.0.append(card) } else { parts.1.append(card) }
            }
            visible.cards = others + selected
        }
        return visible
    }

    var selectedNode: CanvasNode? {
        selection.flatMap { scene?.node(withID: $0) }
    }

    // MARK: Zoom

    var fitViewport: CanvasViewport? {
        scene?.nodeBounds.map { CanvasViewport.fitting($0, in: size, padding: Self.fitPadding) }
    }

    func zoomToFit() {
        if let fitViewport {
            animate(to: fitViewport)
        }
    }

    func zoomToSelection() {
        guard let frame = selectionFrame else { return }
        animate(to: .fitting(frame, in: size, padding: Self.fitPadding))
    }

    /// Around the selected nodes, and the nodes at both ends of the selected connections.
    var selectionFrame: CGRect? {
        guard let canvas = scene?.canvas else { return nil }
        let ends = canvas.edges.filter { selectedEdges.contains($0.id) }.flatMap { [$0.from.node, $0.to.node] }
        return canvas.frame(of: selectedNodes.union(ends))
    }

    func zoomToGroup(_ group: CanvasNode) {
        selection = group.id
        animate(to: .fitting(group.frame, in: size, padding: Self.fitPadding))
    }

    func zoomIn() {
        animate(to: zoomedAroundCenter(viewport.zoomLevelAbove))
    }

    func zoomOut() {
        animate(to: zoomedAroundCenter(viewport.zoomLevelBelow))
    }

    /// Back to 100%, around the middle of the view.
    func resetZoom() {
        animate(to: zoomedAroundCenter(1))
    }

    func setZoom(_ zoom: CGFloat) {
        animate(to: zoomedAroundCenter(zoom))
    }

    /// A pinch or ⌘-scroll: zooms right away around the point under the pointer.
    func zoom(by factor: CGFloat, at viewPoint: CGPoint) {
        animation?.cancel()
        viewport.zoom(by: factor, keeping: viewPoint, in: size)
    }

    /// A two-finger double tap: frames the card under the pointer, or the whole canvas when zoomed in already.
    func smartZoom(at viewPoint: CGPoint) {
        if let card = card(atViewPoint: viewPoint), viewport.zoom < 0.99 {
            selection = card.id
            animate(to: .fitting(card.frame, in: size, padding: Self.fitPadding))
        } else if viewport.zoom < 0.99 {
            var target = viewport
            target.zoom(to: 1, keeping: viewPoint, in: size)
            animate(to: target)
        } else {
            zoomToFit()
        }
    }

    func pan(by translation: CGSize) {
        animation?.cancel()
        viewport.pan(by: translation)
    }

    private func zoomedAroundCenter(_ zoom: CGFloat) -> CanvasViewport {
        var target = viewport
        target.zoom(to: zoom, keeping: CGPoint(x: size.width / 2, y: size.height / 2), in: size)
        return target
    }

    /// Moves to `target` over a quarter of a second, or at once with Reduce Motion on. Every layer of the
    /// board follows the same viewport, so edges and cards stay together while it moves.
    func animate(to target: CanvasViewport) {
        animation?.cancel()
        let start = viewport
        guard start != target else { return }
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            viewport = target
            return
        }
        animation = Task { [weak self] in
            let duration = Duration.milliseconds(250)
            let begin = ContinuousClock.now
            while !Task.isCancelled {
                let progress = min((ContinuousClock.now - begin) / duration, 1)
                let eased = 1 - pow(1 - progress, 3)
                self?.viewport = start.interpolated(to: target, progress: eased)
                if progress >= 1 { break }
                try? await Task.sleep(for: .milliseconds(8))
            }
        }
    }

    // MARK: Hit testing

    func canvasPoint(_ viewPoint: CGPoint) -> CGPoint {
        viewport.canvasPoint(viewPoint, in: size)
    }

    /// The card under a point of the board, groups aside. Selected cards are on top.
    func card(atViewPoint viewPoint: CGPoint) -> CanvasNode? {
        let point = canvasPoint(viewPoint)
        let preferred = selectedNodes.first { scene?.node(withID: $0)?.frame.contains(point) ?? false }
        return scene?.card(at: point, preferring: preferred)
    }

    /// The group or card whose label is under a point of the board. Labels sit above groups, file cards and
    /// link cards, though cards drawn as plain shapes show none.
    func label(atViewPoint viewPoint: CGPoint) -> CanvasNode? {
        guard let scene else { return nil }
        let point = canvasPoint(viewPoint)
        let cardsShowLabels = visible.showsContent
        return scene.nodes.last { node in
            guard node.isGroup || cardsShowLabels else { return false }
            return CanvasMetrics.labelFrame(of: node, zoom: viewport.zoom)?.contains(point) ?? false
        }
    }

    // MARK: Selection

    /// Tab and Shift-Tab: the next card, top to bottom and left to right, moved into view. `false` for a canvas
    /// without cards, so Tab can move the keyboard on instead.
    @discardableResult
    func selectNext(forward: Bool) -> Bool {
        guard let cards = scene?.cardsInReadingOrder, !cards.isEmpty else { return false }
        let index = selection.flatMap { id in cards.firstIndex { $0.id == id } }
        let next = index.map { (forward ? $0 + 1 : $0 - 1 + cards.count) % cards.count } ?? (forward ? 0 : cards.count - 1)
        selection = cards[next].id
        animate(to: viewport.revealing(cards[next].frame, in: size, padding: Self.fitPadding))
        // The VoiceOver cursor stays where it was, so the new card is read out instead.
        AccessibilityNotification.Announcement(cards[next].accessibilityTitle).post()
        return true
    }

    func requestFocus() {
        focusRequests += 1
    }

    /// A block of a text card to scroll to. Each request is new, so asking for the same block again scrolls again.
    struct CardScroll: Equatable {
        let card: String
        let block: Int
        let request: Int
    }

    /// Selects only the card and moves it into view, as a search result or a backlink does in Obsidian when it
    /// opens the canvas: the board moves the least it can, or zooms out to fit a card larger than the view. A text
    /// card also scrolls to the block that holds `line` of its Markdown.
    func focus(card id: String, line: Int? = nil) {
        guard let node = scene?.node(withID: id) else { return }
        selection = id
        if let line, case .text(let text) = node.content, let block = ReadingModel.blockIndex(containingLine: line, in: text) {
            cardScroll = CardScroll(card: id, block: block, request: (cardScroll?.request ?? 0) + 1)
        }
        guard size.width > 0, size.height > 0 else {
            pendingFocus = (id, line)
            return
        }
        let visible = viewport.visibleRect(in: size, margin: -Self.fitPadding)
        let fits = node.frame.width <= visible.width && node.frame.height <= visible.height
        animate(to: fits ? viewport.revealing(node.frame, in: size, padding: Self.fitPadding) : .fitting(node.frame, in: size, padding: Self.fitPadding))
    }

    // MARK: Actions

    /// Return or a double-click: opens a file card's file, and loads a link card's page in the card or, when it
    /// can't load there, in the browser.
    func activate(_ node: CanvasNode) {
        switch node.content {
        case .file: open(node)
        case .link(let address):
            if Self.loadableURL(address) != nil {
                setLive(node.id, true)
            } else {
                openInBrowser(address)
            }
        case .group: zoomToGroup(node)
        case .text, .unknown: break
        }
    }

    /// Opens a file card's file in the app, at its heading or block, or a link card's page in the browser.
    func open(_ node: CanvasNode) {
        switch node.content {
        case .file(let path, let subpath):
            guard let vault, let file = vault.tree.item(atPath: path) else {
                NSSound.beep()
                return
            }
            if file.kind == .note, case .block(let id)? = subpath.flatMap({ LinkSubpath(Self.withoutHash($0)) }) {
                Task { await openNote(file, atBlock: id) }
            } else {
                vault.openEmbedded(file, subpath: subpath.map(Self.withoutHash))
            }
        case .link(let address):
            openInBrowser(address)
        case .text, .group, .unknown:
            break
        }
    }

    /// Opens a note with the caret at the start of the block's last line, which reading view scrolls to as well.
    /// A block the note no longer has opens the note at the top.
    private func openNote(_ note: VaultItem, atBlock id: String) async {
        guard let vault else { return }
        guard let text = await text(of: note), let line = ReadingModel.line(ofBlockID: id, in: text) else {
            vault.reveal(note)
            return
        }
        let location = text.split(separator: "\n", omittingEmptySubsequences: false).prefix(line)
            .reduce(0) { $0 + $1.utf16.count + 1 }
        vault.reveal(note, selecting: NSRange(location: location, length: 0), line: line)
    }

    /// What Edit › Copy puts on the pasteboard for a card: a text card's Markdown or a link card's address.
    func copiedText(for node: CanvasNode) -> String? {
        switch node.content {
        case .text(let text): text
        case .link(let address): address
        case .file, .group, .unknown: nil
        }
    }

    func copy(_ node: CanvasNode) {
        guard let text = copiedText(for: node) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    /// The page a link card can load in place. Only https pages load: App Transport Security blocks plain http
    /// in the app, so those, like `mailto:` and other addresses, open in their own app.
    static func loadableURL(_ address: String) -> URL? {
        guard let url = URL(string: address), url.scheme?.lowercased() == "https" else { return nil }
        return url
    }

    func openInBrowser(_ address: String) {
        guard let url = URL(string: address), url.scheme != nil else {
            NSSound.beep()
            return
        }
        NSWorkspace.shared.open(url)
    }

    /// Whether a link card shows its loaded page now, rather than its title or a plain shape.
    func showsPage(_ node: CanvasNode) -> Bool {
        liveLinks.contains(node.id) && visible.showsContent
    }

    func setLive(_ id: String, _ isLive: Bool) {
        if isLive {
            liveLinks.insert(id)
            selection = id
        } else {
            liveLinks.remove(id)
        }
    }

    // MARK: Content

    /// Whether a selected card takes the scroll for its own content: Markdown or a note taller than the card, a
    /// loaded page or a view another part of the app registers for the file. Anything else lets the board pan,
    /// as in Obsidian, and so does a card drawn as a plain shape.
    func scrollsContent(_ node: CanvasNode) -> Bool {
        guard visible.showsContent else { return false }
        switch node.content {
        case .text:
            return overflowingCards.contains(node.id)
        case .link:
            return liveLinks.contains(node.id)
        case .file(let path, _):
            guard let file = file(atPath: path) else { return false }
            let kind = EmbedKind(file: file)
            if kind == .note {
                return overflowingCards.contains(node.id)
            }
            // An image or a canvas has nothing to scroll.
            return kind != .image && kind != .canvas && EmbedViews.registered[kind] != nil
        case .group, .unknown:
            return false
        }
    }

    func setOverflows(_ id: String, _ overflows: Bool) {
        if overflows {
            overflowingCards.insert(id)
        } else {
            overflowingCards.remove(id)
        }
    }

    /// The file a file card shows, when it's in the vault.
    func file(atPath path: String) -> VaultItem? {
        vault?.tree.item(atPath: path)
    }

    private struct NotePart: Hashable {
        let path: String
        let subpath: String?
    }

    /// What a note card shows: the whole note, or only the heading's section or the block its subpath names.
    func noteCard(_ path: String, subpath: String?, text: String) -> CanvasNoteCard {
        let strict = currentStrictLineBreaks()
        let part = NotePart(path: path, subpath: subpath)
        if let parsed = parsedNotes[part], parsed.text == text {
            return parsed.card
        }
        let card = CanvasNoteCard(note: text, subpath: subpath, strictLineBreaks: strict)
        parsedNotes[part] = (text, card)
        return card
    }

    func blocks(forMarkdown text: String) -> [Block] {
        let strict = currentStrictLineBreaks()
        if let blocks = parsedText[text] {
            return blocks
        }
        let blocks = ReadingModel.blocks(for: text, strictLineBreaks: strict)
        parsedText[text] = blocks
        return blocks
    }

    /// The vault's Strict line breaks, which cards follow as reading view does. Cards parsed under the other value
    /// are dropped first.
    private func currentStrictLineBreaks() -> Bool {
        let strict = vault?.config.strictLineBreaks ?? false
        if strict != parsedWithStrictLineBreaks {
            parsedText = [:]
            parsedNotes = [:]
            parsedWithStrictLineBreaks = strict
        }
        return strict
    }

    /// A note's text from the index, which keeps it current, or from disk before the index has it.
    func text(of note: VaultItem) async -> String? {
        if let entry = await vault?.index.entry(atPath: note.path), entry.metadata != nil {
            return entry.text
        }
        let url = note.url
        return await Task.detached { try? NoteStore.load(url).text }.value
    }

    /// `#Heading` as the file writes a subpath, without its `#`.
    static func withoutHash(_ subpath: String) -> String {
        subpath.hasPrefix("#") ? String(subpath.dropFirst()) : subpath
    }
}
