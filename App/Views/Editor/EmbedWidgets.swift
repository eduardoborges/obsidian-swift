import Accessibility
import AppKit
import VaultKit

/// An embedded image in the editor. On a line of its own it's as wide as its size or its file says, up to the
/// readable width; in the middle of a line it's a thumbnail no taller than about three lines. GIFs play unless the
/// Play animated images setting is off. The image loads off the main thread through the loader reading view uses,
/// so it decodes once for both.
final class EmbedImageWidget: NSView, EditorWidgetContent {
    private enum Phase {
        case loading
        case loaded(LoadedImage)
        case failed
    }

    let location: ImageLocation
    let embed: Embed
    let placement: LiveWidgetAnchor.Placement
    var sizeDidChange: (() -> Void)?
    private var phase = Phase.loading
    private let imageView = PassiveImageView()
    private var failureChip: EmbedChipWidget?
    private var typography = Typography()
    private var loading: Task<Void, Never>?
    nonisolated(unsafe) private var settingsObserver: NSObjectProtocol?

    init(location: ImageLocation, embed: Embed, placement: LiveWidgetAnchor.Placement) {
        self.location = location
        self.embed = embed
        self.placement = placement
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        imageView.imageScaling = .scaleAxesIndependently
        // Reading view follows the same setting through SwiftUI's environment.
        imageView.animates = AccessibilitySettings.animatedImagesEnabled
        imageView.setAccessibilityElement(false)
        imageView.frame = bounds
        imageView.autoresizingMask = [.width, .height]
        addSubview(imageView)
        settingsObserver = NotificationCenter.default.addObserver(
            forName: AccessibilitySettings.animatedImagesEnabledDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.imageView.animates = AccessibilitySettings.animatedImagesEnabled
            }
        }
        load()
    }

    deinit {
        settingsObserver.map(NotificationCenter.default.removeObserver)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// The loader hands back the image it has unless the file changed.
    func reload() {
        load()
    }

    /// For the chip that stands in for an image that can't load.
    func setTypography(_ typography: Typography) {
        self.typography = typography
        failureChip?.setTypography(typography)
        if failureChip != nil {
            sizeDidChange?()
        }
    }

    private func load() {
        loading?.cancel()
        loading = Task { [weak self, location] in
            let image = await EmbedImageLoader.shared.image(at: location)
            guard !Task.isCancelled else { return }
            self?.show(image)
        }
    }

    private func show(_ image: LoadedImage?) {
        if let image {
            if case .loaded(let shown) = phase, shown.image === image.image { return }
            phase = .loaded(image)
            imageView.image = image.image
            failureChip?.removeFromSuperview()
            failureChip = nil
        } else {
            if case .failed = phase { return }
            phase = .failed
            imageView.image = nil
            let chip = EmbedChipWidget(symbol: "photo.badge.exclamationmark", title: name, placement: placement)
            chip.setTypography(typography)
            chip.frame = bounds
            chip.autoresizingMask = [.width, .height]
            addSubview(chip)
            failureChip = chip
        }
        needsDisplay = true
        sizeDidChange?()
    }

    var failure: String? {
        guard case .failed = phase else { return nil }
        return switch location {
        case .file: "This image can't be shown here. Double-click to open it in its default app."
        case .web(let url) where url.isDataURI: "This image can't be shown. Press Return to edit its Markdown."
        case .web(let url): "Couldn't load the image from \(url.host() ?? "the web"). Double-click to open it in the browser."
        }
    }

    private var name: String {
        switch location {
        case .file(let url): url.lastPathComponent
        case .web(let url): embed.displayText.isEmpty ? (url.host() ?? "Image") : embed.displayText
        }
    }

    func preferredSize(maxWidth: CGFloat) -> CGSize {
        switch phase {
        case .loaded(let image):
            return fitted(image.naturalSize, maxWidth: maxWidth)
        case .loading:
            if let size = embed.size, let height = size.height {
                return fitted(CGSize(width: size.width, height: height), maxWidth: maxWidth)
            }
            return placement == .inline ? CGSize(width: 16, height: 16) : CGSize(width: min(CGFloat(embed.size?.width ?? 160), maxWidth), height: 32)
        case .failed:
            return failureChip?.preferredSize(maxWidth: maxWidth) ?? .zero
        }
    }

    private func fitted(_ natural: CGSize, maxWidth: CGFloat) -> CGSize {
        var size = EmbedSize.displaySize(natural: natural, requested: embed.size, maxWidth: maxWidth)
        if placement == .inline, size.height > EditorWidgetHost.inlineMaxHeight {
            size = CGSize(width: size.width * EditorWidgetHost.inlineMaxHeight / size.height, height: EditorWidgetHost.inlineMaxHeight)
        }
        return CGSize(width: max(size.width.rounded(), 1), height: max(size.height.rounded(), 1))
    }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        layer?.cornerRadius = bounds.width > 96 ? 8 : 2
        if case .loading = phase {
            layer?.backgroundColor = NSColor.quaternarySystemFill.cgColor
        } else {
            layer?.backgroundColor = nil
        }
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsDisplay = true
    }
}

/// Leaves clicks to the widget around it.
private final class PassiveImageView: NSImageView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// A file shown by its icon and name: in the middle of a line, and on a line of its own for the kinds the editor
/// can't show in place yet, like PDFs, videos and audio.
final class EmbedChipWidget: NSView, EditorWidgetContent {
    let symbol: String
    let title: String
    let placement: LiveWidgetAnchor.Placement
    var sizeDidChange: (() -> Void)?
    private var typography = Typography()

    init(symbol: String, title: String, placement: LiveWidgetAnchor.Placement) {
        self.symbol = symbol
        self.title = title
        self.placement = placement
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool { true }

    func setTypography(_ typography: Typography) {
        guard typography != self.typography else { return }
        self.typography = typography
        needsDisplay = true
        sizeDidChange?()
    }

    // In a line the chip fits the line's height, so its text is a little smaller than the note's.
    private var font: NSFont { placement == .inline ? .systemFont(ofSize: typography.scaled(13)) : typography.bodyFont }
    private var height: CGFloat { typography.scaled(placement == .inline ? 20 : 34) }
    private var padding: CGFloat { typography.scaled(placement == .inline ? 6 : 12) }
    private var iconWidth: CGFloat { typography.scaled(placement == .inline ? 14 : 18) }
    private var gap: CGFloat { typography.scaled(6) }

    func preferredSize(maxWidth: CGFloat) -> CGSize {
        let textWidth = ceil((title as NSString).size(withAttributes: [.font: font]).width)
        return CGSize(width: min(2 * padding + iconWidth + gap + textWidth, maxWidth), height: height)
    }

    override func draw(_ dirtyRect: NSRect) {
        let radius: CGFloat = placement == .inline ? 5 : 10
        NSColor.quaternarySystemFill.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill()

        let configuration = NSImage.SymbolConfiguration(pointSize: font.pointSize - 1, weight: .regular)
            .applying(.init(paletteColors: [.secondaryLabelColor]))
        if let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(configuration) {
            let size = image.size
            let target = NSRect(x: padding + (iconWidth - size.width) / 2, y: (bounds.height - size.height) / 2, width: size.width, height: size.height)
            image.draw(in: target, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }

        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingMiddle
        let textHeight = ceil(font.ascender - font.descender)
        let textX = padding + iconWidth + gap
        let textRect = NSRect(x: textX, y: (bounds.height - textHeight) / 2, width: max(bounds.width - textX - padding, 0), height: textHeight)
        (title as NSString).draw(with: textRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: [
            .font: font, .foregroundColor: NSColor.labelColor, .paragraphStyle: paragraph,
        ])
    }
}

/// An embed of a file that isn't in the vault, shown the way the note writes it, dimmed, like a link to nothing.
final class MissingEmbedWidget: NSView, EditorWidgetContent {
    let text: String
    var sizeDidChange: (() -> Void)?
    private var font = Typography().bodyFont

    init(embed: Embed) {
        text = embed.linkText
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool { true }

    func setTypography(_ typography: Typography) {
        guard typography.bodyFont != font else { return }
        font = typography.bodyFont
        needsDisplay = true
        sizeDidChange?()
    }

    private var attributes: [NSAttributedString.Key: Any] {
        [.font: font, .foregroundColor: MarkdownStyles.unresolvedLinkColor]
    }

    /// As tall as the font's ascent and descent, so the text's baseline lands on the line's.
    func preferredSize(maxWidth: CGFloat) -> CGSize {
        let width = ceil((text as NSString).size(withAttributes: attributes).width)
        return CGSize(width: min(width, maxWidth), height: ceil(font.ascender - font.descender))
    }

    override func draw(_ dirtyRect: NSRect) {
        (text as NSString).draw(at: .zero, withAttributes: attributes)
    }
}
