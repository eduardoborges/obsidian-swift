import AppKit
import VaultKit

/// The fold controls around the editor's text, as in Obsidian: a chevron in the margin by the line under the pointer
/// when it can fold, a chevron and an ellipsis on each folded line, which unfold it, and a chevron after the title of
/// each callout that folds. They're buttons over the text, so VoiceOver and tooltips reach them.
@MainActor
final class FoldGutter {
    struct Control: Equatable {
        let fold: FoldRanges.Fold
        let isFolded: Bool
        /// The text of the line, for VoiceOver and the tooltip.
        let title: String
    }

    var onToggle: (FoldRanges.Fold) -> Void = { _ in }
    private weak var textView: LiveTextView?
    private weak var layout: LiveLayoutManager?
    private var tracker: LivePreviewTracker?
    private var controls: [Control] = []
    private var chevrons: [Int: FoldButton] = [:]
    private var chips: [Int: FoldButton] = [:]
    private var needsPositioning = false

    func attach(_ textView: LiveTextView, layout: LiveLayoutManager, tracker: LivePreviewTracker) {
        self.textView = textView
        self.layout = layout
        self.tracker = tracker
    }

    /// Shows these controls, by the first line of their folds, in place of the ones before.
    func show(_ controls: [Control]) {
        guard controls != self.controls else { return }
        self.controls = controls
        let headers = Set(controls.map(\.fold.header.location))
        for (header, button) in chevrons where !headers.contains(header) {
            button.removeFromSuperview()
            chevrons[header] = nil
        }
        for (header, button) in chips where !controls.contains(where: { $0.fold.header.location == header && $0.showsChip }) {
            button.removeFromSuperview()
            chips[header] = nil
        }
        for control in controls {
            let header = control.fold.header.location
            let chevron = chevrons[header] ?? makeButton(.chevron, header: header)
            chevron.configure(control)
            if control.showsChip {
                (chips[header] ?? makeButton(.chip, header: header)).configure(control)
            }
        }
        setNeedsPositioning()
    }

    /// The buttons that show, for VoiceOver, in the order of the note.
    var shownButtons: [FoldButton] {
        controls.flatMap { control in
            [chevrons[control.fold.header.location], control.showsChip ? chips[control.fold.header.location] : nil].compactMap { $0 }
        }
        .filter { !$0.isHidden }
    }

    private func makeButton(_ style: FoldButton.Style, header: Int) -> FoldButton {
        let button = FoldButton(style: style) { [weak self] in
            guard let self, let control = controls.first(where: { $0.fold.header.location == header }) else { return }
            onToggle(control.fold)
        }
        button.isHidden = true
        textView?.addSubview(button)
        switch style {
        case .chevron: chevrons[header] = button
        case .chip: chips[header] = button
        }
        return button
    }

    // MARK: Positioning

    /// Moves the buttons with their lines once layout is done, which an edit, a fold or a new width all change.
    func setNeedsPositioning() {
        guard !needsPositioning else { return }
        needsPositioning = true
        DispatchQueue.main.async { [weak self] in self?.position() }
    }

    private func position() {
        needsPositioning = false
        guard let textView, let layout, let tracker, let storage = textView.textStorage else { return }
        let origin = textView.textContainerOrigin
        for control in controls {
            let fold = control.fold
            let header = fold.header.location
            let block = NSMaxRange(fold.header) <= storage.length ? self.block(for: fold, in: tracker) : nil
            // A fold inside another folded one shows nothing.
            let frames = block.flatMap { layout.isFolded(at: header) ? nil : frames(for: control, block: $0, layout: layout) }
            place(chevrons[header], at: frames?.chevron, origin: origin)
            place(chips[header], at: frames?.chip, origin: origin)
        }
    }

    private func place(_ button: FoldButton?, at frame: NSRect?, origin: NSPoint) {
        guard let button else { return }
        guard let frame else {
            button.isHidden = true
            return
        }
        let moved = frame.offsetBy(dx: origin.x, dy: origin.y).integral
        if button.frame != moved {
            button.frame = moved
        }
        button.isHidden = false
    }

    /// The live preview block that starts the fold, which places its controls.
    private func block(for fold: FoldRanges.Fold, in tracker: LivePreviewTracker) -> LivePreview.Block? {
        tracker.blocks(in: NSRange(location: fold.header.location, length: 0)).first { block in
            guard block.range.location == fold.header.location else { return false }
            switch (block.kind, fold.kind) {
            case (.heading, .heading), (.callout, .callout): return true
            case (.bullet, .listItem), (.task, .listItem), (.ordered, .listItem): return true
            default: return false
            }
        }
    }

    private func frames(for control: Control, block: LivePreview.Block, layout: LiveLayoutManager) -> (chevron: NSRect, chip: NSRect?)? {
        let side = FoldButton.chevronSide
        if control.fold.isCallout {
            // After the title, or after the type that stands in for a missing one.
            guard let end = layout.endOfVisibleText(onLine: control.fold.header) else { return nil }
            var x = end.minX
            if let placeholder = layout.calloutPlaceholder(for: block), let icon = layout.markerRect(for: block) {
                x = icon.maxX + 8 + placeholder.size().width
            }
            return (NSRect(x: x + 4, y: end.midY - side / 2, width: side, height: side), nil)
        }
        guard let chevron = layout.foldChevronRect(for: block) else { return nil }
        let square = NSRect(x: chevron.midX - side / 2, y: chevron.midY - side / 2, width: side, height: side)
        guard control.showsChip, let end = layout.endOfVisibleText(onLine: control.fold.header) else { return (square, nil) }
        let chip = FoldButton.chipSize
        return (square, NSRect(x: end.minX + 6, y: end.midY - chip.height / 2, width: chip.width, height: chip.height))
    }
}

private extension FoldGutter.Control {
    /// A folded heading or list item ends with an ellipsis that unfolds it. A callout's chevron says enough.
    var showsChip: Bool { isFolded && !fold.isCallout }
}

/// A chevron that folds or unfolds a line, or the ellipsis at the end of a folded one.
final class FoldButton: NSButton {
    enum Style {
        case chevron, chip
    }

    static let chevronSide: CGFloat = 16
    static let chipSize = CGSize(width: 26, height: 15)

    private let style: Style
    private let handler: () -> Void

    init(style: Style, action handler: @escaping () -> Void) {
        self.style = style
        self.handler = handler
        super.init(frame: .zero)
        isBordered = false
        // A click leaves the keyboard with the text.
        refusesFirstResponder = true
        target = self
        self.action = #selector(toggle)
        switch style {
        case .chevron:
            imagePosition = .imageOnly
            contentTintColor = .secondaryLabelColor
        case .chip:
            title = "…"
            font = .systemFont(ofSize: 11, weight: .semibold)
            contentTintColor = .secondaryLabelColor
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(_ control: FoldGutter.Control) {
        let title = control.title.isEmpty ? "" : " “\(control.title)”"
        let verb = control.isFolded ? "Unfold" : "Fold"
        switch style {
        case .chevron:
            let symbol = control.isFolded ? "chevron.right" : "chevron.down"
            image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 11, weight: .semibold))
            toolTip = control.isFolded ? "Unfold" : "Fold"
        case .chip:
            toolTip = "Show the folded lines"
        }
        setAccessibilityLabel(verb + title)
    }

    @objc private func toggle() {
        handler()
    }

    override func draw(_ dirtyRect: NSRect) {
        if style == .chip {
            NSColor.quaternarySystemFill.setFill()
            NSBezierPath(roundedRect: bounds, xRadius: bounds.height / 2, yRadius: bounds.height / 2).fill()
        }
        super.draw(dirtyRect)
    }
}
