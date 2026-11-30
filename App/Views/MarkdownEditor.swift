import AppKit
import SwiftUI
import VaultKit

/// Source editor: an `NSTextView` with Markdown highlighting, find bar and undo.
struct MarkdownEditor: NSViewRepresentable {
    @Binding var text: String

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let textView = ReadableTextView(usingTextLayoutManager: true)
        context.coordinator.textView = textView
        textView.delegate = context.coordinator
        textView.textStorage?.delegate = context.coordinator

        textView.isRichText = false
        textView.allowsUndo = true
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.isContinuousSpellCheckingEnabled = true
        // Markdown is plain text: curly quotes or "--" turned into a dash would change the source.
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.drawsBackground = false
        textView.typingAttributes = EditorStyler.baseAttributes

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
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.text = $text
        guard let textView = scrollView.documentView as? NSTextView, textView.string != text else { return }
        textView.string = text
    }

    final class Coordinator: NSObject, NSTextViewDelegate, NSTextStorageDelegate {
        var text: Binding<String>
        weak var textView: NSTextView?
        private var skippedRestyle = false

        init(text: Binding<String>) {
            self.text = text
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            text.wrappedValue = textView.string
            // Composition just ended: style what was skipped while it was in progress.
            if skippedRestyle, !textView.hasMarkedText(), let storage = textView.textStorage {
                skippedRestyle = false
                EditorStyler.apply(to: storage)
            }
        }

        func textStorage(
            _ textStorage: NSTextStorage,
            didProcessEditing editedMask: NSTextStorageEditActions,
            range editedRange: NSRange,
            changeInLength delta: Int
        ) {
            guard editedMask.contains(.editedCharacters) else { return }
            // Restyling mid-composition (accents, dead keys, CJK input) would break the marked text.
            if textView?.hasMarkedText() == true {
                skippedRestyle = true
                return
            }
            EditorStyler.apply(to: textStorage)
        }
    }
}

/// Keeps lines at a readable length by growing the side insets on wide windows.
private final class ReadableTextView: NSTextView {
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        let side = max(Typography.horizontalMargin, (newSize.width - Typography.readableWidth) / 2)
        let inset = NSSize(width: side, height: 28)
        if textContainerInset != inset {
            textContainerInset = inset
        }
    }
}

private enum EditorStyler {
    static let baseFont = NSFont.systemFont(ofSize: Typography.bodySize)

    static let baseAttributes: [NSAttributedString.Key: Any] = {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = Typography.lineSpacing
        return [.font: baseFont, .foregroundColor: NSColor.labelColor, .paragraphStyle: paragraph]
    }()

    /// Restyles the whole note on every edit. Simpler than tracking dirty ranges, and fast enough for notes.
    static func apply(to storage: NSTextStorage) {
        storage.setAttributes(baseAttributes, range: NSRange(location: 0, length: storage.length))

        for span in SyntaxHighlighter.spans(in: storage.string) {
            switch span.role {
            case .frontmatter:
                storage.addAttributes([
                    .font: NSFont.monospacedSystemFont(ofSize: Typography.codeSize, weight: .regular),
                    .foregroundColor: NSColor.secondaryLabelColor,
                ], range: span.range)
            case .heading(let level):
                storage.addAttribute(.font, value: NSFont.systemFont(ofSize: Typography.headingSize(level: level), weight: .bold), range: span.range)
            case .strong:
                addTrait(.boldFontMask, to: storage, in: span.range)
            case .emphasis:
                addTrait(.italicFontMask, to: storage, in: span.range)
            case .strikethrough:
                storage.addAttributes([
                    .strikethroughStyle: NSUnderlineStyle.single.rawValue,
                    .foregroundColor: NSColor.secondaryLabelColor,
                ], range: span.range)
            case .code:
                storage.addAttributes([
                    .font: NSFont.monospacedSystemFont(ofSize: Typography.codeSize, weight: .regular),
                    .backgroundColor: NSColor.quaternarySystemFill,
                ], range: span.range)
            case .link:
                storage.addAttribute(.foregroundColor, value: NSColor.linkColor, range: span.range)
            case .tag:
                storage.addAttributes([
                    .foregroundColor: NSColor.systemPurple,
                    .backgroundColor: NSColor.systemPurple.withAlphaComponent(0.12),
                ], range: span.range)
            case .quote:
                storage.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: span.range)
            case .marker:
                storage.addAttribute(.foregroundColor, value: NSColor.tertiaryLabelColor, range: span.range)
            }
        }
    }

    private static func addTrait(_ trait: NSFontTraitMask, to storage: NSTextStorage, in range: NSRange) {
        storage.enumerateAttribute(.font, in: range) { value, subrange, _ in
            let font = value as? NSFont ?? baseFont
            storage.addAttribute(.font, value: NSFontManager.shared.convert(font, toHaveTrait: trait), range: subrange)
        }
    }
}
