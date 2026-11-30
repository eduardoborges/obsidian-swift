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
        textView.onCompositionEnd = { [weak coordinator = context.coordinator] in
            DispatchQueue.main.async { coordinator?.compositionEnded() }
        }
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
        textView.typingAttributes = MarkdownStyles.baseAttributes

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
        // The binding lags behind while an accent is being composed, so don't push it back mid-composition.
        guard let textView = scrollView.documentView as? NSTextView, textView.string != text, !textView.hasMarkedText() else { return }
        textView.string = text
        textView.undoManager?.removeAllActions()
    }

    final class Coordinator: NSObject, NSTextViewDelegate, NSTextStorageDelegate {
        var text: Binding<String>
        weak var textView: NSTextView?
        private var skippedRestyle = false

        init(text: Binding<String>) {
            self.text = text
        }

        func textDidChange(_ notification: Notification) {
            // Mid-composition text holds a half-typed accent; autosave shouldn't write it.
            guard let textView = notification.object as? NSTextView, !textView.hasMarkedText() else { return }
            text.wrappedValue = textView.string
            // Composition just ended: style what was skipped while it was in progress.
            if skippedRestyle, !textView.hasMarkedText(), let storage = textView.textStorage {
                skippedRestyle = false
                MarkdownStyles.apply(SyntaxHighlighter.spans(in: storage.string), to: storage)
            }
        }

        /// A composition can end without inserting anything new, as when a click lands mid-accent.
        /// `textDidChange` doesn't run then, so catch up here.
        func compositionEnded() {
            guard let textView, !textView.hasMarkedText(), let storage = textView.textStorage else { return }
            if textView.string != text.wrappedValue {
                text.wrappedValue = textView.string
            }
            if skippedRestyle {
                skippedRestyle = false
                MarkdownStyles.apply(SyntaxHighlighter.spans(in: storage.string), to: storage)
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
            MarkdownStyles.apply(SyntaxHighlighter.spans(in: textStorage.string), to: textStorage)
        }
    }
}

/// Keeps lines at a readable length by growing the side insets on wide windows.
private final class ReadableTextView: NSTextView {
    var onCompositionEnd: (() -> Void)?

    override func unmarkText() {
        super.unmarkText()
        onCompositionEnd?()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        let side = max(Typography.horizontalMargin, (newSize.width - Typography.readableWidth) / 2)
        let inset = NSSize(width: side, height: 28)
        if textContainerInset != inset {
            textContainerInset = inset
        }
    }
}
