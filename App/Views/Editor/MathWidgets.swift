import AppKit
import VaultKit

/// A formula in the visual editor, drawn over its TeX while the caret is elsewhere. In a line it sits on the text's
/// baseline. One with its own lines is centered on them. While it renders it takes the room of a line.
final class MathWidgetContent: NSView, EditorWidgetContent {
    var sizeDidChange: (() -> Void)?
    private let tex: String
    private let display: Bool
    private let isBlock: Bool
    /// The font of the text the formula is in.
    private let font: NSFont
    private var rendered: (request: WebRenderer.FormulaRequest, result: WebRenderer.Rendered<WebRenderer.Formula>)?
    private var rendering: Task<Void, Never>?

    init(tex: String, display: Bool, isBlock: Bool, font: NSFont) {
        self.tex = tex
        self.display = display
        self.isBlock = isBlock
        self.font = font
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        rendering?.cancel()
    }

    override var isFlipped: Bool { true }

    var failure: String? {
        guard case .failure(let failure)? = result else { return nil }
        return "The formula doesn't render: \(failure.message). Press Return to edit it."
    }

    private var request: WebRenderer.FormulaRequest {
        WebRenderer.FormulaRequest(tex: tex, display: display, fontSize: font.pointSize, appearance: .init(effectiveAppearance))
    }

    private var result: WebRenderer.Rendered<WebRenderer.Formula>? {
        let request = request
        return rendered?.request == request ? rendered?.result : WebRenderer.shared.cachedFormula(request)
    }

    private var descent: CGFloat { -font.descender }

    private var sourceAttributes: [NSAttributedString.Key: Any] {
        [.font: NSFont.monospacedSystemFont(ofSize: font.pointSize * 0.9, weight: .regular), .foregroundColor: NSColor.systemRed]
    }

    func preferredSize(maxWidth: CGFloat) -> CGSize {
        switch result {
        case .success(let formula)?:
            let size = fitted(formula.image.size, maxWidth: maxWidth)
            if isBlock {
                return CGSize(width: maxWidth, height: ceil(size.height))
            }
            // The host puts an inline widget's bottom where the text's descent ends, so a formula that reaches
            // less far below the baseline gets room under it to sit on the baseline.
            return CGSize(width: ceil(size.width), height: ceil(size.height + max(descent - formula.depth, 0)))
        case .failure?:
            let size = (tex as NSString).size(withAttributes: sourceAttributes)
            return CGSize(width: isBlock ? maxWidth : ceil(min(size.width, maxWidth)), height: ceil(size.height))
        case nil:
            let line = ceil(font.ascender - font.descender)
            return CGSize(width: isBlock ? maxWidth : line, height: line)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        switch result {
        case .success(let formula)?:
            let size = fitted(formula.image.size, maxWidth: bounds.width)
            let x = isBlock ? (bounds.width - size.width) / 2 : 0
            formula.image.draw(in: NSRect(x: x, y: 0, width: size.width, height: size.height))
        case .failure?:
            let size = (tex as NSString).size(withAttributes: sourceAttributes)
            let x = isBlock ? max((bounds.width - size.width) / 2, 0) : 0
            (tex as NSString).draw(in: NSRect(x: x, y: 0, width: bounds.width - x, height: bounds.height), withAttributes: sourceAttributes)
        case nil:
            break
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        render()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        render()
        needsDisplay = true
    }

    private func fitted(_ size: CGSize, maxWidth: CGFloat) -> CGSize {
        guard size.width > maxWidth, size.width > 0 else { return size }
        return CGSize(width: maxWidth, height: size.height * maxWidth / size.width)
    }

    private func render() {
        let request = request
        guard rendered?.request != request else { return }
        if let cached = WebRenderer.shared.cachedFormula(request) {
            rendered = (request, cached)
            return
        }
        rendering?.cancel()
        rendering = Task { [weak self] in
            let result = await WebRenderer.shared.formula(request)
            guard let self, !Task.isCancelled else { return }
            rendered = (request, result)
            needsDisplay = true
            sizeDidChange?()
        }
    }
}

extension EditorWidgetHost {
    private struct MathIdentity: Hashable {
        let tex: String
        let isDisplay: Bool
        let isBlock: Bool
        let fontSize: CGFloat
    }

    /// A formula shows drawn in its line, or as a block over the lines it has to itself. A double-click or Return
    /// shows its TeX.
    func plan(for math: LivePreview.MathSpan, in storage: NSTextStorage) -> EmbedWidgetPlan {
        let attributes = math.range.location < storage.length ? storage.attributes(at: math.range.location, effectiveRange: nil) : [:]
        let font = attributes[.font] as? NSFont ?? MarkdownStyles.baseFont
        // A block lines up with the text of the list item or quote it's in.
        let indent = math.isAlone ? (attributes[.paragraphStyle] as? NSParagraphStyle)?.firstLineHeadIndent ?? 0 : 0
        return EmbedWidgetPlan(
            identity: MathIdentity(tex: math.source, isDisplay: math.isDisplay, isBlock: math.isAlone, fontSize: font.pointSize),
            placement: math.isAlone ? .block : .inline,
            indent: indent,
            label: "Formula, \(math.source)",
            help: "Press Return to edit the formula",
            isImage: true,
            open: nil,
            menu: [WidgetMenuItem("Edit Formula", action: nil)],
            makeContent: { MathWidgetContent(tex: math.source, display: math.isDisplay, isBlock: math.isAlone, font: font) }
        )
    }
}
