import AppKit
import SwiftUI
import VaultKit

nonisolated extension NSAttributedString.Key {
    /// On the first character of text that an editor widget stands in for: the room the widget takes.
    /// The value is a `LiveWidgetAnchor`.
    static let liveWidget = NSAttributedString.Key("ObsidianSwiftLiveWidget")
}

/// The room an editor widget takes in the text, which `LiveLayoutManager` makes while the widget's text is hidden.
/// A block takes the whole line its text is on. A widget below a line's text makes the line taller under the
/// text. An inline widget takes its width in the line, and the line grows to fit its height above the text.
nonisolated final class LiveWidgetAnchor: NSObject {
    typealias Placement = LivePreview.EmbedSpan.Placement

    let widgetID: Int
    let placement: Placement
    let size: CGSize

    init(widgetID: Int, placement: Placement, size: CGSize) {
        self.widgetID = widgetID
        self.placement = placement
        self.size = size
    }

    // The debug check that restyles a note from scratch compares attributes, and it gets the same widget's anchor.
    override func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? LiveWidgetAnchor else { return false }
        return widgetID == other.widgetID && placement == other.placement && size == other.size
    }

    override var hash: Int { widgetID }
}

// MARK: - Layout

nonisolated extension LiveLayoutManager {
    /// Space above and below a block.
    static let blockPadding: CGFloat = 6

    /// The widget anchored at `index`, while its text is hidden. A folded line hides its widgets too.
    func widgetAnchor(at index: Int) -> LiveWidgetAnchor? {
        guard let storage = textStorage, index < storage.length,
              let hidden = storage.attribute(.liveHidden, at: index, effectiveRange: nil) as? Int,
              hidden != LiveHidden.folded.rawValue else { return nil }
        return storage.attribute(.liveWidget, at: index, effectiveRange: nil) as? LiveWidgetAnchor
    }

    /// How far an inline widget reaches below the baseline: as far as the text around it.
    func inlineDescent(at index: Int) -> CGFloat {
        let font = textStorage?.attribute(.font, at: index, effectiveRange: nil) as? NSFont ?? typography.bodyFont
        return -font.descender
    }

    /// An inline widget's first character is a control glyph laid out as whitespace, and this is its width.
    func layoutManager(
        _ layoutManager: NSLayoutManager,
        boundingBoxForControlGlyphAt glyphIndex: Int,
        for textContainer: NSTextContainer,
        proposedLineFragment proposedRect: NSRect,
        glyphPosition: NSPoint,
        characterIndex charIndex: Int
    ) -> NSRect {
        if let slot = checkboxSlot(at: charIndex) {
            return slot
        }
        if let separator = subpathSeparator(at: charIndex) {
            return NSRect(x: 0, y: 0, width: separator.size().width, height: 1)
        }
        guard let anchor = widgetAnchor(at: charIndex), anchor.placement == .inline else { return .zero }
        return NSRect(origin: .zero, size: anchor.size)
    }

    /// Makes room on a line for its widgets: a block sets the line's height, an inline widget sits on the
    /// baseline, so the line grows above the text, and widgets below the text make it grow under the text.
    /// Returns whether the line changed.
    func fitWidgets(
        on characters: NSRange,
        lineFragmentRect: UnsafeMutablePointer<NSRect>,
        lineFragmentUsedRect: UnsafeMutablePointer<NSRect>,
        baselineOffset: UnsafeMutablePointer<CGFloat>
    ) -> Bool {
        guard let storage = textStorage else { return false }
        var blockHeight: CGFloat?
        var ascent: CGFloat = 0
        storage.enumerateAttribute(.liveWidget, in: characters) { value, range, _ in
            guard value != nil, let anchor = widgetAnchor(at: range.location) else { return }
            switch anchor.placement {
            case .block: blockHeight = anchor.size.height + 2 * Self.blockPadding
            case .inline: ascent = max(ascent, anchor.size.height - inlineDescent(at: range.location))
            case .belowLine: break
            }
        }

        if let blockHeight {
            lineFragmentRect.pointee.size.height = blockHeight
            lineFragmentUsedRect.pointee.size.height = blockHeight
            baselineOffset.pointee = min(baselineOffset.pointee, blockHeight)
            return true
        }
        var changed = false
        if ascent > baselineOffset.pointee {
            let growth = ceil(ascent - baselineOffset.pointee)
            lineFragmentRect.pointee.size.height += growth
            lineFragmentUsedRect.pointee.size.height += growth
            baselineOffset.pointee += growth
            changed = true
        }
        let below = belowLineWidgets(in: characters).reduce(0) { $0 + $1.room }
        if below > 0 {
            lineFragmentRect.pointee.size.height += below
            lineFragmentUsedRect.pointee.size.height += below
            changed = true
        }
        return changed
    }

    /// The widgets under the text of a line, in the order of the text, with the height each takes there.
    func belowLineWidgets(in characters: NSRange) -> [(location: Int, room: CGFloat)] {
        guard let storage = textStorage else { return [] }
        var widgets: [(location: Int, room: CGFloat)] = []
        storage.enumerateAttribute(.liveWidget, in: characters) { value, range, _ in
            guard value != nil, let anchor = widgetAnchor(at: range.location), anchor.placement == .belowLine else { return }
            widgets.append((range.location, anchor.size.height + 2 * Self.blockPadding))
        }
        return widgets
    }

    /// The widgets under the text of the line `glyph` is on.
    func belowLineWidgets(onLineOf glyph: Int) -> [(location: Int, room: CGFloat)] {
        guard glyph < numberOfGlyphs else { return [] }
        var glyphs = NSRange()
        lineFragmentRect(forGlyphAt: glyph, effectiveRange: &glyphs)
        return belowLineWidgets(in: characterRange(forGlyphRange: glyphs, actualGlyphRange: nil))
    }

    /// How much taller an inline widget made the line above its text, which moved down by as much.
    func widgetGrowth(atGlyph glyph: Int, font: NSFont) -> CGFloat {
        max(location(forGlyphAt: glyph).y - defaultBaselineOffset(for: font), 0)
    }

    func layoutManager(_ layoutManager: NSLayoutManager, didCompleteLayoutFor textContainer: NSTextContainer?, atEnd layoutFinishedFlag: Bool) {
        guard let onLayout else { return }
        // Layout runs on the main thread, as the text view that owns this layout manager does.
        MainActor.assumeIsolated {
            onLayout()
        }
    }
}

extension LiveTextView {
    /// The caret on a line that a picture made taller keeps the height of the text, at the bottom where the text is.
    /// The room under the text for widgets below the line doesn't count.
    func insertionRect(fitting rect: NSRect) -> NSRect {
        var rect = rect
        guard let layout = layoutManager as? LiveLayoutManager else { return rect }
        if let container = textContainer {
            let point = NSPoint(x: rect.midX - textContainerOrigin.x, y: rect.minY - textContainerOrigin.y + 1)
            let below = layout.belowLineWidgets(onLineOf: layout.glyphIndex(for: point, in: container)).reduce(0) { $0 + $1.room }
            if below > 0, rect.height > below {
                rect.size.height -= below
            }
        }
        let font = typingAttributes[.font] as? NSFont ?? layout.typography.bodyFont
        let height = ceil(font.ascender - font.descender + font.leading) + layout.typography.lineSpacing
        guard rect.height > height + 4 else { return rect }
        return NSRect(x: rect.minX, y: rect.maxY - height, width: rect.width, height: height)
    }

    // A text view lists none of its subviews for accessibility and answers hit tests itself, so without these
    // VoiceOver never reaches a widget or the properties panel above the text.

    /// The panel first, since it sits above the text.
    override func accessibilityChildren() -> [Any]? {
        [header].compactMap { $0 } + (super.accessibilityChildren() ?? []) + shownWidgets
    }

    // AppKit asks on the main thread, as it does for the rest of the view's accessibility.
    nonisolated override func accessibilityHitTest(_ point: NSPoint) -> Any? {
        let view = MainActor.assumeIsolated { subview(atScreenPoint: point) }
        return view?.accessibilityHitTest(point) ?? super.accessibilityHitTest(point)
    }

    private func subview(atScreenPoint point: NSPoint) -> NSView? {
        guard let window else { return nil }
        return ([header].compactMap { $0 } + shownWidgets).last { view in
            window.convertToScreen(view.convert(view.bounds, to: nil)).contains(point)
        }
    }

    /// In the order of the note, with the fold controls among them.
    private var shownWidgets: [NSView] {
        subviews.filter { ($0 is EditorWidgetView || $0 is FoldButton) && !$0.isHidden }
            .sorted { ($0.frame.minY, $0.frame.minX) < ($1.frame.minY, $1.frame.minX) }
    }
}

// MARK: - Widgets

/// The view an editor widget shows. The host sizes it, places it over its text and hides it while the caret
/// shows the text.
protocol EditorWidgetContent: NSView {
    /// The size the view wants, no wider than `maxWidth`. A block's height is the room its line gets.
    func preferredSize(maxWidth: CGFloat) -> CGSize
    /// Set by the host. The view calls it when the size it wants changes, as when an image finishes loading.
    var sizeDidChange: (() -> Void)? { get set }
    /// The view has controls of its own, as a card with buttons does. Clicks go to them instead of selecting the
    /// widget, and VoiceOver can step into the widget to reach them.
    var handlesClicks: Bool { get }
    /// A file in the vault changed, so a view that shows one can load it again.
    func reload()
    /// Why the view can't show its file, as for an image that doesn't decode. The widget's help says so, and a
    /// double-click opens the file in its default app instead.
    var failure: String? { get }
    /// The view's own context menu for a right-click in it, as on a table's cell, shown instead of the widget's menu.
    func contextMenu(for event: NSEvent) -> NSMenu?
    /// Files the view shows inside it, as a table does in its cells, for File › Embedded Files.
    var embeds: [Embed] { get }
    /// VoiceOver's press, in place of opening the widget's file, as a table edits its first cell. Returns false when
    /// the view has nothing of its own to do.
    func activate() -> Bool
    /// The vault's font size, set as the view is made and again when it changes. A view whose size follows it calls
    /// `sizeDidChange`.
    func setTypography(_ typography: Typography)
    /// The note's text changed some other way than through the view, as by Undo or a reload, before the restyle
    /// that hands the view its new text. A table closes the cell it edits, which may hold another cell's text now.
    func textDidChangeElsewhere()
}

extension EditorWidgetContent {
    var handlesClicks: Bool { false }
    func reload() {}
    var failure: String? { nil }
    func contextMenu(for event: NSEvent) -> NSMenu? { nil }
    var embeds: [Embed] { [] }
    func activate() -> Bool { false }
    func textDidChangeElsewhere() {}
    func setTypography(_ typography: Typography) {}
}

/// A SwiftUI view in an editor widget. It handles its own clicks, and tells the host when its size changes, as
/// when it finishes loading.
final class HostedWidgetContent<Content: View>: NSView, EditorWidgetContent {
    var sizeDidChange: (() -> Void)? {
        get { relay.action }
        set { relay.action = newValue }
    }
    var handlesClicks: Bool { true }
    private let controller: NSHostingController<SizeReporting<Content>>
    private let relay = SizeRelay()
    /// Whether a right-click opens the SwiftUI view's own context menus, like those on a base's column headers, cards
    /// and view menu. Where the view has none, the widget's menu opens.
    private let hasContextMenus: Bool

    init(rootView: Content, hasContextMenus: Bool = false) {
        self.hasContextMenus = hasContextMenus
        controller = NSHostingController(rootView: SizeReporting(content: rootView, relay: relay))
        // The host sets the frame, so the view shouldn't push constraints of its own.
        controller.sizingOptions = []
        super.init(frame: .zero)
        controller.view.frame = bounds
        controller.view.autoresizingMask = [.width, .height]
        addSubview(controller.view)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func preferredSize(maxWidth: CGFloat) -> CGSize {
        let size = controller.sizeThatFits(in: CGSize(width: maxWidth, height: .greatestFiniteMagnitude))
        return CGSize(width: min(ceil(size.width), maxWidth), height: ceil(size.height))
    }

    /// The view is outside the window's SwiftUI tree, so it gets the font size through its root.
    func setTypography(_ typography: Typography) {
        controller.rootView.typography = typography
    }

    func contextMenu(for event: NSEvent) -> NSMenu? {
        guard hasContextMenus, let hostingView = controller.view.superview else { return nil }
        var view = controller.view.hitTest(hostingView.convert(event.locationInWindow, from: nil))
        while let current = view, current !== self {
            if let menu = current.menu(for: event) {
                return menu
            }
            view = current.superview
        }
        return nil
    }

    /// Shows `rootView` in place of the current one. SwiftUI keeps the state of any view it finds in the same place.
    func update(rootView: Content) {
        controller.rootView = SizeReporting(content: rootView, relay: relay, typography: controller.rootView.typography)
    }
}

/// Holds the host's callback for the hosted view, which exists before the host can set one.
final class SizeRelay {
    var action: (() -> Void)?
}

/// Lays the view out at the height it wants rather than the one the host last gave it, so a change shows up as a
/// new geometry. Width counts as well: a view can get wider at the same height, like a spinner that turns into a
/// file chip, and then spills out of the frame it had. The controller's `preferredContentSize` changes too, but it
/// isn't observable.
struct SizeReporting<Content: View>: View {
    let content: Content
    let relay: SizeRelay
    var typography = Typography()

    var body: some View {
        content
            .environment(\.typography, typography)
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGSize.self) { $0.size } action: { _ in relay.action?() }
    }
}

/// The view each kind of file shows as in the editor when its embed has a line to itself, or goes under the text
/// of the line it's in, the editor's counterpart of `EmbedViews`. A package that renders a kind adds its line
/// here, as in `.pdf: { PDFEmbedWidget(request: $0) }`, and a SwiftUI view goes in a `HostedWidgetContent`. A
/// kind left out shows a card (notes) or a file chip (the rest). In the line itself, images show as a thumbnail
/// and other files as a chip.
enum EditorEmbedWidgets {
    static let registered: [EmbedKind: (EmbedRequest) -> any EditorWidgetContent] = [
        .image: { EmbedImageWidget(location: .file($0.file.url), embed: $0.embed, placement: .block) },
        .base: { HostedWidgetContent(rootView: BaseEmbedView.view(for: $0), hasContextMenus: true) },
        .pdf: { HostedWidgetContent(rootView: PDFEmbedView(request: $0)) },
        .video: { HostedWidgetContent(rootView: MediaEmbedView(request: $0)) },
        .audio: { HostedWidgetContent(rootView: MediaEmbedView(request: $0)) },
        .canvas: { HostedWidgetContent(rootView: CanvasEmbedView(request: $0)) },
        .note: { HostedWidgetContent(rootView: NoteEmbedView(request: $0)) },
    ]
}

/// Shows rendered blocks in the visual editor over the text they stand for, which stays in the note and hides:
/// images and other embeds, tables and formulas. Each widget is an `NSView` on top of the text view,
/// anchored to the first character of its text with a `.liveWidget` attribute, which tells the layout manager how
/// much room to make. Widgets keep their view across restyles, so an image doesn't load again on every
/// keystroke, and only widgets near the visible part of the note get placed.
@MainActor
final class EditorWidgetHost {
    /// The note the editor shows, which embeds resolve from, and the vault that opens their files.
    var context = BlockContext(resolver: LinkResolver(tree: []))
    /// The edits since the last restyle, which the widgets' ranges don't include yet, as while an accent or IME
    /// text is being composed.
    var pendingEdit: () -> LivePreviewTracker.Edit? = { nil }
    /// Gets the note's embeds in order whenever they change, for File › Embedded Files.
    var onEmbedsChange: ([Embed]) -> Void = { _ in }
    /// Gets the selected widget's embed whenever the selection changes, for Edit › Edit Embed Link.
    var onSelectionChange: (SelectedEmbed?) -> Void = { _ in }
    /// `nil` until the first list goes out, so a new editor always sends one, even an empty one, in place of the
    /// list the last note's editor sent.
    private var publishedEmbeds: [Embed]?
    /// Set while a widget writes its own change into the note, which the restyle after it doesn't tell the widgets
    /// about as a change made elsewhere.
    var isApplyingWidgetEdit = false
    /// The table cell the caret is in, in the table's Markdown, as last sent to the menus.
    var tableCaret: TableCaret?
    /// The vault's font size, which the widgets' text follows.
    var typography = Typography() {
        didSet {
            guard typography != oldValue else { return }
            for widget in widgets {
                widget.view.content.setTypography(typography)
            }
            resized.formUnion(widgets.map(\.id))
            // Hosted views lay out at the new size on their next pass.
            DispatchQueue.main.async { [weak self] in self?.updateSizes() }
        }
    }

    final class Widget {
        let id: Int
        /// Which widget this is, so a restyle can hand the view on to the same embed at a new place.
        let identity: AnyHashable
        /// The embed or code block as of the last restyle, moved along with the edits since.
        var span: WidgetSpan
        let placement: LiveWidgetAnchor.Placement
        let view: EditorWidgetView
        var anchor: LiveWidgetAnchor
        /// How far a block sits from the left edge of the text, to line up with its list item.
        var indent: CGFloat
        /// How far a block keeps from the right edge of the text, to stay inside the callout around it.
        var trailing: CGFloat = 0
        /// What a double-click does.
        let open: (() -> Void)?
        /// What a double-click does once the content reports a failure.
        let openFailed: (() -> Void)?
        /// A file in the vault changed while the widget was out of sight.
        var needsReload = false

        var range: NSRange { span.range }
        var anchorLocation: Int { span.anchor }

        init(id: Int, identity: AnyHashable, span: WidgetSpan, placement: LiveWidgetAnchor.Placement,
             view: EditorWidgetView, indent: CGFloat, open: (() -> Void)?, openFailed: (() -> Void)?) {
            self.id = id
            self.identity = identity
            self.span = span
            self.placement = placement
            self.view = view
            self.indent = indent
            self.open = open
            self.openFailed = openFailed
            anchor = LiveWidgetAnchor(widgetID: id, placement: placement, size: .zero)
        }
    }

    private(set) weak var textView: LiveTextView?
    private weak var layout: LiveLayoutManager?
    private(set) var widgets: [Widget] = []
    private var nextID = 0
    private var needsPositioning = false
    private var resized: Set<Int> = []
    private var containerWidth: CGFloat = 0
    private var generation: Int?
    nonisolated(unsafe) private var observers: [NSObjectProtocol] = []

    /// The height an image in the middle of a line can take: about three lines.
    static let inlineMaxHeight: CGFloat = 60

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    func attach(_ textView: LiveTextView, layout: LiveLayoutManager) {
        self.textView = textView
        self.layout = layout
        layout.onLayout = { [weak self] in self?.setNeedsPositioning() }
        publishEmbeds()
        // Clears a selection the last note's editor left behind.
        selectionDidChange(to: nil)

        let center = NotificationCenter.default
        textView.postsFrameChangedNotifications = true
        observers.append(center.addObserver(forName: NSView.frameDidChangeNotification, object: textView, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.widthMayHaveChanged() }
        })
        if let clipView = textView.enclosingScrollView?.contentView {
            clipView.postsBoundsChangedNotifications = true
            observers.append(center.addObserver(forName: NSView.boundsDidChangeNotification, object: clipView, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.setNeedsPositioning() }
            })
        }
    }

    // MARK: Restyling

    /// Places widgets for the embeds in `preview`, which covers `range` of the text, and takes off the ones that
    /// were there. `edit` turned the text the widgets were placed in into the current one; widgets outside `range`
    /// move along with it. Runs inside the restyle's `beginEditing`, right after the styles, which cleared the
    /// anchors in `range`.
    func restyle(_ preview: LivePreview, in range: NSRange, after edit: LivePreviewTracker.Edit?, storage: NSTextStorage) {
        // Before any view is handed to another embed or taken off, which would end a cell's editing and write it.
        if edit != nil, !isApplyingWidgetEdit {
            for widget in widgets {
                widget.view.content.textDidChangeElsewhere()
            }
        }
        var reusable: [Widget] = []
        var kept: [Widget] = []
        var edited: Set<Int> = []
        let replacedEnd = edit.map { NSMaxRange($0.range) - $0.changeInLength }
        for widget in widgets {
            if let edit, let replacedEnd {
                if widget.range.location >= replacedEnd {
                    widget.span = widget.span.offset(by: edit.changeInLength)
                } else if NSMaxRange(widget.range) > edit.range.location {
                    // The edit changed the embed's own text.
                    reusable.append(widget)
                    edited.insert(widget.id)
                    continue
                }
            }
            if NSLocationInRange(widget.range.location, range) {
                reusable.append(widget)
            } else {
                kept.append(widget)
            }
        }

        // The same embed can show more than once, so each identity keeps its widgets in the order of the text.
        var pool = Dictionary(grouping: reusable.sorted { $0.range.location < $1.range.location }, by: \.identity)
        let text = storage.mutableString
        // The first lines of the list items, which carry the indent of their text, for the embeds on the lines
        // under them.
        let listItems = preview.blocks.filter {
            switch $0.kind {
            case .bullet, .ordered, .task: true
            default: false
            }
        }
        let spans = preview.embeds.map(WidgetSpan.embed) + preview.renderedCodeBlocks.map(WidgetSpan.codeBlock)
            + preview.renderedTables.map(WidgetSpan.table) + preview.math.map(WidgetSpan.math)
        for span in spans.sorted(by: { $0.range.location < $1.range.location }) {
            let plan = switch span {
            case .embed(let embed): plan(for: embed, in: storage, listItems: listItems)
            case .codeBlock(let block): plan(for: block, in: storage)
            case .table(let table): plan(for: table, in: storage, listItems: listItems)
            case .math(let math): plan(for: math, in: storage)
            }
            let widget: Widget
            let candidates = pool[plan.identity] ?? []
            let place = plan.staysInPlace
                // One the edit only moved comes first. One whose text it changed may be gone, as when it was deleted.
                ? candidates.firstIndex { $0.range.location == span.range.location && !edited.contains($0.id) }
                    ?? candidates.firstIndex { $0.range.location == span.range.location }
                : candidates.indices.first
            if let place {
                let reused = candidates[place]
                pool[plan.identity]?.remove(at: place)
                widget = reused
                widget.span = span
                widget.indent = plan.indent
                widget.trailing = plan.trailing
                if let update = plan.update {
                    update(widget.view.content)
                    widget.view.configure(label: plan.label, help: plan.help, isImage: plan.isImage, menu: plan.menu)
                }
            } else {
                nextID += 1
                let content = plan.makeContent()
                content.setTypography(typography)
                let view = EditorWidgetView(content: content, host: self, widgetID: nextID)
                view.configure(label: plan.label, help: plan.help, isImage: plan.isImage, menu: plan.menu)
                widget = Widget(id: nextID, identity: plan.identity, span: span, placement: plan.placement,
                                view: view, indent: plan.indent, open: plan.open, openFailed: plan.openFailed)
                widget.trailing = plan.trailing
                view.content.sizeDidChange = { [weak self, id = widget.id] in self?.contentSizeDidChange(id) }
                view.isHidden = true
                textView?.addSubview(view)
            }
            widget.anchor = LiveWidgetAnchor(widgetID: widget.id, placement: widget.placement, size: size(of: widget))
            if span.anchor < text.length {
                storage.addAttribute(.liveWidget, value: widget.anchor, range: NSRange(location: span.anchor, length: 1))
            }
            kept.append(widget)
        }

        for widget in pool.values.joined() {
            remove(widget)
        }
        widgets = kept
        setNeedsPositioning()
        publishEmbeds()
    }

    /// A restyle can run while SwiftUI updates the editor, which can't change state then, so this waits a turn.
    private func publishEmbeds() {
        let embeds = widgets.sorted { $0.range.location < $1.range.location }.flatMap { $0.span.embed.map { [$0] } ?? $0.view.content.embeds }
        guard embeds != publishedEmbeds else { return }
        publishedEmbeds = embeds
        DispatchQueue.main.async { [weak self] in
            guard let self, let publishedEmbeds else { return }
            onEmbedsChange(publishedEmbeds)
        }
    }

    /// Called by a widget as it gains or loses the keyboard. Waits a turn, as `publishEmbeds` does.
    func selectionDidChange(to id: Int?) {
        tableCaret = nil
        let selected = id.map { id in
            var selected = SelectedEmbed(host: ObjectIdentifier(self), widgetID: id, editTitle: widget(id)?.span.editTitle ?? "Edit Embed Link") { [weak self] in
                self?.editSource(of: id)
            }
            if let table = widget(id)?.view.content as? TableWidgetContent {
                selected.editCell = { [weak table] in table?.edit(.init(row: 0, column: 0)) }
            }
            return selected
        }
        DispatchQueue.main.async { [weak self] in
            self?.onSelectionChange(selected)
        }
    }

    /// Adds the anchors this host has placed to `storage`, a copy of the note restyled from scratch, so the debug
    /// check that compares it with the editor sees the same attributes. A widget missing for an embed shows up as
    /// a difference.
    func addAnchors(for embeds: [LivePreview.EmbedSpan], to storage: NSTextStorage) {
        for span in embeds {
            guard let widget = widgets.first(where: { $0.range == span.range }), span.range.location < storage.length else { continue }
            storage.addAttribute(.liveWidget, value: widget.anchor, range: NSRange(location: span.range.location, length: 1))
        }
        for widget in widgets where widget.span.embed == nil && widget.anchorLocation < storage.length {
            storage.addAttribute(.liveWidget, value: widget.anchor, range: NSRange(location: widget.anchorLocation, length: 1))
        }
    }

    /// Lets images whose file changed load again. `generation` goes up each time the vault's index sees a change,
    /// which includes every save of the note, so widgets out of sight wait until they show.
    func reload(generation: Int) {
        defer { self.generation = generation }
        guard let previous = self.generation, previous != generation else { return }
        for widget in widgets {
            if widget.view.isHidden {
                widget.needsReload = true
            } else {
                widget.view.content.reload()
            }
        }
    }

    private func remove(_ widget: Widget) {
        if let textView, textView.window?.firstResponder === widget.view {
            textView.window?.makeFirstResponder(textView)
        }
        widget.view.removeFromSuperview()
    }

    // MARK: Sizes

    private func size(of widget: Widget) -> CGSize {
        widget.view.content.preferredSize(maxWidth: maxWidth(for: widget))
    }

    private func maxWidth(for widget: Widget) -> CGFloat {
        var width = Typography.readableWidth
        if let container = textView?.textContainer, container.size.width > 100 {
            width = min(width, container.size.width - 2 * container.lineFragmentPadding)
        }
        return max(width - (widget.placement == .inline ? 0 : widget.indent + widget.trailing), 40)
    }

    private func contentSizeDidChange(_ id: Int) {
        widget(id)?.view.contentStateDidChange()
        resized.insert(id)
        DispatchQueue.main.async { [weak self] in self?.updateSizes() }
    }

    private func widthMayHaveChanged() {
        guard let width = textView?.textContainer?.size.width, width != containerWidth else {
            setNeedsPositioning()
            return
        }
        containerWidth = width
        resized.formUnion(widgets.map(\.id))
        // The text container follows the view's new width once the frame change is done.
        DispatchQueue.main.async { [weak self] in self?.updateSizes() }
    }

    /// Gives the widgets whose size changed new anchors, so their lines get laid out again.
    private func updateSizes() {
        guard !resized.isEmpty, let textView, let storage = textView.textStorage else { return }
        // Until the restyle the ranges point at old places, and the anchors would land on the wrong characters.
        guard pendingEdit() == nil else { return }
        let ids = resized
        resized = []
        var changed: [Widget] = []
        for widget in widgets where ids.contains(widget.id) {
            let size = size(of: widget)
            guard size != widget.anchor.size else { continue }
            widget.anchor = LiveWidgetAnchor(widgetID: widget.id, placement: widget.placement, size: size)
            changed.append(widget)
        }
        guard !changed.isEmpty else { return }
        storage.beginEditing()
        for widget in changed where widget.anchorLocation < storage.length {
            storage.addAttribute(.liveWidget, value: widget.anchor, range: NSRange(location: widget.anchorLocation, length: 1))
        }
        storage.endEditing()
        setNeedsPositioning()
    }

    // MARK: Positioning

    func setNeedsPositioning() {
        guard !needsPositioning else { return }
        needsPositioning = true
        DispatchQueue.main.async { [weak self] in self?.positionWidgets() }
    }

    /// Puts each widget near the visible part of the note over the room its text was given, and hides the rest,
    /// along with every widget whose text the caret shows.
    private func positionWidgets() {
        needsPositioning = false
        guard let textView, let layout, let container = textView.textContainer, let storage = textView.textStorage else { return }
        if !resized.isEmpty { updateSizes() }

        // A screen's height above and below, so scrolling doesn't show a widget appearing.
        let visible = textView.visibleRect
        let origin = textView.textContainerOrigin
        var nearby = NSRange(location: 0, length: 0)
        if !visible.isEmpty {
            let area = visible.insetBy(dx: 0, dy: -visible.height).offsetBy(dx: -origin.x, dy: -origin.y)
            let glyphs = layout.glyphRange(forBoundingRect: area, in: container)
            nearby = layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        }

        let edit = pendingEdit()
        for widget in widgets {
            let location = edit.map { $0.map(NSRange(location: widget.anchorLocation, length: 0)).location } ?? widget.anchorLocation
            let isShown = location < storage.length && NSLocationInRange(location, nearby) && layout.widgetAnchor(at: location) != nil
            if isShown {
                if widget.needsReload {
                    widget.needsReload = false
                    widget.view.content.reload()
                }
                let frame = self.frame(of: widget, at: location, layout: layout, container: container, origin: origin)
                if widget.view.frame != frame {
                    widget.view.frame = frame
                }
            }
            if widget.view.isHidden == isShown {
                widget.view.isHidden = !isShown
            }
        }
    }

    /// Where the widget goes with its text at `location`, which is ahead of its range during a composition.
    private func frame(of widget: Widget, at location: Int, layout: LiveLayoutManager, container: NSTextContainer, origin: NSPoint) -> NSRect {
        let glyph = layout.glyphIndexForCharacter(at: location)
        let line = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        let size = widget.anchor.size
        switch widget.placement {
        case .block:
            // After whatever shows before it on the line, like an ordered list's number. A code block's widget hides
            // all of its lines, so it starts at its own indent, even one left of the code's.
            let indent = container.lineFragmentPadding + widget.indent
            let x = if case .codeBlock = widget.span { indent } else { max(indent, layout.location(forGlyphAt: glyph).x) }
            return NSRect(x: origin.x + line.minX + x, y: origin.y + line.minY + LiveLayoutManager.blockPadding, width: size.width, height: size.height)
        case .inline:
            let point = layout.location(forGlyphAt: glyph)
            let baseline = line.minY + point.y
            return NSRect(
                x: origin.x + line.minX + point.x,
                y: origin.y + baseline + layout.inlineDescent(at: location) - size.height,
                width: size.width, height: size.height
            )
        case .belowLine:
            // Under the text, and under the widgets before it on the same line.
            let used = layout.lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: nil)
            let widgets = layout.belowLineWidgets(onLineOf: glyph)
            let room = widgets.reduce(0) { $0 + $1.room }
            let above = widgets.filter { $0.location < location }.reduce(0) { $0 + $1.room }
            return NSRect(
                x: origin.x + line.minX + container.lineFragmentPadding + widget.indent,
                y: origin.y + used.maxY - room + above + LiveLayoutManager.blockPadding,
                width: size.width, height: size.height
            )
        }
    }

    // MARK: Actions

    func widget(_ id: Int) -> Widget? {
        widgets.first { $0.id == id }
    }

    /// Gives the keyboard back to the text with the caret inside the embed's text, which shows it for editing.
    func editSource(of id: Int) {
        guard let widget = widget(id) else { return }
        placeCaret(widget.span.editingCaret)
    }

    /// Leaves the widget forward (→, ↓) or backward (←, ↑), for the text next to it or the block next to it.
    func leave(_ id: Int, forward: Bool) {
        guard let widget = widget(id) else { return }
        switch exit(from: widget, forward: forward) {
        case .caret(let caret): placeCaret(caret)
        case .block(let range): widgets.first { $0.range == range }.map(select)
        case .none: NSSound.beep()
        }
    }

    /// Esc goes back to the text after the widget, or before it, without showing a block's text or the YAML. With
    /// neither around, the caret goes back to where it was.
    func deselect(_ id: Int) {
        guard let textView, let widget = widget(id) else { return }
        for forward in [true, false] {
            if case .caret(let caret) = exit(from: widget, forward: forward) {
                placeCaret(caret)
                return
            }
        }
        textView.window?.makeFirstResponder(textView)
    }

    /// Hands the keyboard to the text, with the caret where typing or pasting with the widget selected goes (a new
    /// line under a block), and has `insert` put the text there.
    func insert(from id: Int, _ insert: (NSTextView) -> Void) {
        guard let textView, let widget = widget(id), let storage = textView.textStorage else { return }
        let edit = widget.span.insertion(in: storage.mutableString)
        textView.window?.makeFirstResponder(textView)
        if !edit.replacement.isEmpty {
            guard textView.shouldChangeText(in: edit.range, replacementString: edit.replacement) else { return }
            storage.replaceCharacters(in: edit.range, with: edit.replacement)
            textView.didChangeText()
        }
        if let caret = edit.caret {
            textView.setSelectedRange(NSRange(location: caret, length: 0))
        }
        insert(textView)
    }

    private func exit(from widget: Widget, forward: Bool) -> LivePreview.EmbedSpan.Exit {
        guard let textView else { return .none }
        return widget.span.exit(forward: forward, in: textView.string as NSString, blocks: widgets.map(\.span).filter(\.isAlone))
    }

    private func placeCaret(_ caret: Int) {
        guard let textView else { return }
        textView.window?.makeFirstResponder(textView)
        textView.setSelectedRange(NSRange(location: min(caret, (textView.string as NSString).length), length: 0))
        textView.scrollRangeToVisible(textView.selectedRange())
    }

    /// Selects a widget, scrolled into view first so it shows.
    private func select(_ widget: Widget) {
        guard let textView, let layout, let container = textView.textContainer else { return }
        let frame = frame(of: widget, at: widget.anchorLocation, layout: layout, container: container, origin: textView.textContainerOrigin)
        textView.scrollToVisible(frame.insetBy(dx: 0, dy: -LiveLayoutManager.blockPadding))
        positionWidgets()
        if !widget.view.isHidden {
            textView.window?.makeFirstResponder(widget.view)
        }
    }

    /// Takes the embed out of the note as one step that Undo brings back.
    func delete(_ id: Int, actionName: String = "Delete") {
        guard let textView, let widget = widget(id), let storage = textView.textStorage else { return }
        let range = widget.span.deletionRange(in: storage.mutableString)
        guard NSMaxRange(range) <= storage.length else { return }
        textView.window?.makeFirstResponder(textView)
        guard textView.shouldChangeText(in: range, replacementString: "") else { return }
        storage.replaceCharacters(in: range, with: "")
        textView.didChangeText()
        textView.undoManager?.setActionName(actionName)
        textView.setSelectedRange(NSRange(location: range.location, length: 0))
    }

    /// Puts the embed's Markdown on the pasteboard, so pasting it in a note embeds the same file.
    func copy(_ id: Int) {
        guard let textView, let widget = widget(id) else { return }
        let text = textView.string as NSString
        guard NSMaxRange(widget.range) <= text.length else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text.substring(with: widget.range), forType: .string)
    }

    /// Whether the text could take what's on the pasteboard, for Paste with a widget selected.
    func canPaste(_ item: NSMenuItem) -> Bool {
        textView?.validateMenuItem(item) ?? false
    }

    /// Select All selects the note's text, as it does with the caret in it.
    func selectAll(from id: Int) {
        guard let textView else { return }
        textView.window?.makeFirstResponder(textView)
        textView.selectAll(nil)
    }

    func open(_ id: Int) {
        guard let widget = widget(id) else { return }
        if widget.view.content.failure != nil, let openFailed = widget.openFailed {
            openFailed()
        } else if let open = widget.open {
            open()
        } else {
            editSource(of: id)
        }
    }
}

// MARK: - Embeds

extension EditorWidgetHost {
    /// What an embed shows as, and what can be done with it.
    struct EmbedWidgetPlan {
        let identity: AnyHashable
        let placement: LiveWidgetAnchor.Placement
        let indent: CGFloat
        /// Room a block leaves on its right, as `Widget.trailing`.
        var trailing: CGFloat = 0
        let label: String
        let help: String
        let isImage: Bool
        let open: (() -> Void)?
        /// The app's own viewer can't show what the widget couldn't, so this opens it elsewhere.
        var openFailed: (() -> Void)? = nil
        let menu: [WidgetMenuItem]
        let makeContent: () -> any EditorWidgetContent
        /// Hands a reused view what changed in its text, for a widget whose identity outlasts its text, as a table's
        /// does so that the cell being edited keeps the keyboard. Its label and help are set again too.
        var update: ((any EditorWidgetContent) -> Void)? = nil
        /// Reuses only the widget already at the span's place: one the edit moved there, or one whose own text the edit
        /// changed. Otherwise any widget of the same identity can take the span, in the order of the text.
        var staysInPlace = false
    }

    private struct EmbedIdentity: Hashable {
        let embed: Embed
        /// The vault path it resolves to, or the web address.
        let target: String?
        let isBlock: Bool
        /// The note the embed is in, for the kinds that read it: a base's `this` and the links a PDF copies. A rename or
        /// move of the note then shows them again.
        var notePath: String?
    }

    /// An embed of a vault file shows the file: a block on a line of its own and, in the middle of a line, a view
    /// under the line's text, a thumbnail or a chip. A web image shows the same way, and an embed of a missing file
    /// shows its text, dimmed.
    private func plan(for span: LivePreview.EmbedSpan, in storage: NSTextStorage, listItems: [LivePreview.Block]) -> EmbedWidgetPlan {
        let embed = span.embed
        if let url = embed.remoteURL {
            let placement: LiveWidgetAnchor.Placement = span.isAlone ? .block : .inline
            let name = embed.displayText.isEmpty ? "Image" : embed.displayText
            return EmbedWidgetPlan(
                identity: EmbedIdentity(embed: embed, target: url.absoluteString, isBlock: span.isAlone),
                placement: placement,
                indent: span.isAlone ? indent(for: span, in: storage, listItems: listItems) : 0,
                label: name,
                // A `data:` image is in the note itself, so there's nothing to open.
                help: url.isDataURI ? "Press Return to edit the image's Markdown" : "Double-click to open \(url.host() ?? "the image") in the browser",
                isImage: true,
                open: url.isDataURI ? nil : { NSWorkspace.shared.open(url) },
                openFailed: url.isDataURI ? nil : { NSWorkspace.shared.open(url) },
                menu: (url.isDataURI ? [] : [WidgetMenuItem("Open in Browser") { NSWorkspace.shared.open(url) }]) + [.editLink],
                makeContent: { EmbedImageWidget(location: .web(url), embed: embed, placement: placement) }
            )
        }

        guard let file = context.file(for: embed) else {
            // A block keeps its line, so its text lines up with the list item it's under.
            return EmbedWidgetPlan(
                identity: EmbedIdentity(embed: embed, target: nil, isBlock: span.isAlone),
                placement: span.isAlone ? .block : .inline,
                indent: span.isAlone ? indent(for: span, in: storage, listItems: listItems) : 0,
                label: "\(embed.linkText), not in the vault",
                help: "There's no file named “\(embed.displayText)” in the vault. Double-click to edit the link.",
                isImage: false,
                open: nil,
                menu: [.editLink],
                makeContent: { MissingEmbedWidget(embed: embed) }
            )
        }

        let request = EmbedRequest(embed: embed, file: file, context: context)
        let kind = request.kind
        let name = file.url.lastPathComponent
        let placement = span.placement(for: kind)
        let makeContent: () -> any EditorWidgetContent
        if placement == .inline, kind == .image {
            makeContent = { EmbedImageWidget(location: .file(file.url), embed: embed, placement: .inline) }
        } else if placement != .inline, let make = EditorEmbedWidgets.registered[kind] {
            makeContent = { make(request) }
        } else if placement != .inline, kind == .note || kind == .base || kind == .canvas {
            makeContent = { HostedWidgetContent(rootView: EmbedCard(request: request)) }
        } else {
            makeContent = { EmbedChipWidget(symbol: kind.symbol, title: name, placement: placement) }
        }
        let readsNote = kind == .base || kind == .pdf
        return EmbedWidgetPlan(
            identity: EmbedIdentity(embed: embed, target: file.path, isBlock: span.isAlone, notePath: readsNote ? context.notePath : nil),
            placement: placement,
            indent: placement == .inline ? 0 : indent(for: span, in: storage, listItems: listItems, underText: placement == .belowLine),
            label: kind == .image ? caption(of: embed) ?? "\(kind.title), \(name)" : "\(kind.title), \(request.title)",
            help: "Double-click to open “\(request.title)”",
            isImage: kind == .image,
            open: request.open,
            openFailed: request.openInDefaultApp,
            menu: [
                WidgetMenuItem("Open", action: request.open),
                WidgetMenuItem("Open in Default App", action: request.openInDefaultApp),
                WidgetMenuItem("Show in Finder", action: request.showInFinder),
                .editLink,
            ],
            makeContent: makeContent
        )
    }

    /// The text the note gives an image, as reading view reads it out: the alt text, or an alias that isn't a size.
    private func caption(of embed: Embed) -> String? {
        let text = switch embed.source {
        case .wiki(let link): link.size == nil ? link.alias : nil
        case .markdown(_, let alt): alt
        }
        return text?.isEmpty == false ? text : nil
    }

    /// A block starts where its line's text would: past a quote's indent, and at the text of the list item that
    /// holds it. A widget under a line's text lines up with the text of the paragraph's wrapped lines. `listItems`
    /// are the first lines of the items, in order.
    private func indent(for span: LivePreview.EmbedSpan, in storage: NSTextStorage, listItems: [LivePreview.Block], underText: Bool = false) -> CGFloat {
        indent(at: span.range.location, listDepth: span.listDepth, in: storage, listItems: listItems, underText: underText)
    }

    func indent(at location: Int, listDepth: Int?, in storage: NSTextStorage, listItems: [LivePreview.Block], underText: Bool = false) -> CGFloat {
        let paragraph = paragraphStyle(at: location, in: storage)
        let textIndent = (underText ? paragraph?.headIndent : paragraph?.firstLineHeadIndent) ?? 0
        // A line under an item's first has only the indent of the quote around the list, if any, so the item's own
        // line says where its text starts.
        let item = listDepth.flatMap { itemLine(holding: location, depth: $0, in: listItems) }
        let itemIndent = item.flatMap { paragraphStyle(at: $0.location, in: storage)?.firstLineHeadIndent } ?? 0
        return max(textIndent, itemIndent)
    }

    private func paragraphStyle(at location: Int, in storage: NSTextStorage) -> NSParagraphStyle? {
        location < storage.length ? storage.attribute(.paragraphStyle, at: location, effectiveRange: nil) as? NSParagraphStyle : nil
    }

    /// The first line of the item at `depth` that holds `location`: the last item at that depth to start before it,
    /// since the items between them are nested in it.
    private func itemLine(holding location: Int, depth: Int, in items: [LivePreview.Block]) -> NSRange? {
        // Binary search: a long list restyles whole, with all its embeds, on every keystroke in it.
        var low = 0
        var high = items.count
        while low < high {
            let middle = (low + high) / 2
            if items[middle].range.location <= location {
                low = middle + 1
            } else {
                high = middle
            }
        }
        return items[..<low].last { $0.depth == depth }?.range
    }
}

/// A context menu item of an editor widget.
struct WidgetMenuItem {
    let title: String
    /// `nil` puts the caret in the embed's text, as Return does.
    let action: (() -> Void)?

    init(_ title: String, action: (() -> Void)?) {
        self.title = title
        self.action = action
    }

    static let editLink = WidgetMenuItem("Edit Link", action: nil)
}
