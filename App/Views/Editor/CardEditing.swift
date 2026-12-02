import AppKit
import VaultKit

/// What changes when a note editor edits a canvas text card in place, as Obsidian's canvas edits a card with its
/// note editor. The editor sits over the card at the board's zoom, inside the card's margins, so the text stays
/// where the card shows it. Typing undoes on a stack of its own, and the window's stack gets the whole edit as one
/// step once it ends. Escape, or the keyboard going anywhere outside the editor, ends the edit.
struct CardEditing {
    /// The board's zoom, which the editor is magnified to.
    var zoom: CGFloat
    /// Where a double-click on the card landed, in the editor's points from its top left. The caret goes there.
    var caretPoint: CGPoint?
    /// Called with `true` for Escape, which gives the board the keyboard back, and `false` when the keyboard went
    /// somewhere else.
    var onEnd: (_ returningFocus: Bool) -> Void
    /// Gets the editor, which the board asks for text still in a table cell before it ends the edit.
    var onAttach: (NoteTextEditor) -> Void = { _ in }

    /// With the line's own padding, the text starts where the card's text does when it isn't edited.
    static let margins = NSSize(width: 15, height: 16)

    /// A scroll view that magnifies the text to the board's zoom. The text is set at the card's own size, since a
    /// font sized by the zoom would be set wider at small sizes and break lines before the card does.
    func makeScrollView() -> NSScrollView {
        let scrollView = MagnifiedTextScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.minMagnification = CanvasViewport.minimumZoom
        scrollView.maxMagnification = CanvasViewport.maximumZoom
        scrollView.magnification = zoom
        return scrollView
    }

    /// Follows the board's zoom, keeping the first visible line in place.
    func update(_ scrollView: NSScrollView) {
        guard scrollView.magnification != zoom else { return }
        let top = NSPoint(x: 0, y: max(scrollView.contentView.bounds.minY, 0))
        scrollView.magnification = zoom
        scrollView.contentView.scroll(to: top)
        scrollView.reflectScrolledClipView(scrollView.contentView)
        // AppKit decides on the scroller while the editor still has the old zoom's size, so it can stay for text that
        // fits.
        DispatchQueue.main.async { [weak scrollView] in scrollView?.tile() }
    }

    /// Gives the new editor the keyboard, and puts the caret at `caretPoint` when there is one.
    func focus(_ textView: NSTextView) {
        textView.takeFocus()
        if let caretPoint {
            placeCaret(at: caretPoint, in: textView)
        }
    }

    /// Waits a moment, as `reveal` does, for the text to be laid out at the card's width.
    private func placeCaret(at point: CGPoint, in textView: NSTextView, attemptsLeft: Int = 10) {
        guard textView.window != nil, textView.bounds.width > 0 else {
            guard attemptsLeft > 0 else { return }
            Task {
                try? await Task.sleep(for: .milliseconds(50))
                placeCaret(at: point, in: textView, attemptsLeft: attemptsLeft - 1)
            }
            return
        }
        // The text view starts scrolled to its top, magnified by the zoom.
        let index = textView.characterIndexForInsertion(at: NSPoint(x: point.x / zoom, y: point.y / zoom))
        textView.setSelectedRange(NSRange(location: index, length: 0))
    }

    /// The text view gave up the keyboard. A table cell or another view inside the editor can take it without
    /// ending the edit, and so can the command palette, which runs its command on the card. So this waits to see
    /// where the keyboard went.
    func textViewDidResign(_ textView: NSTextView) {
        DispatchQueue.main.async { [weak textView] in
            // An editor already out of the window belonged to an edit that has ended.
            guard let textView, let window = textView.window else { return }
            if let scrollView = textView.enclosingScrollView, let responder = window.firstResponder as? NSView,
               responder.isDescendant(of: scrollView) {
                return
            }
            if ((window.firstResponder as? NSTextView)?.delegate as? NSView)?.identifier == CommandPalette.fieldIdentifier {
                return
            }
            onEnd(false)
        }
    }
}

/// A card editor's scroll view. It keeps the text view as wide as the visible area at any magnification, which
/// autoresizing doesn't, because magnifying changes the clip view's bounds and not its frame.
final class MagnifiedTextScrollView: NSScrollView {
    override func tile() {
        super.tile()
        guard let documentView else { return }
        // The card's legacy scroller shrinks with the board, so the text gives up only that much room here. The
        // scroller lies over the text's right margin for the rest, when the margin is wide enough.
        if scrollerStyle == .legacy, let scroller = verticalScroller, !scroller.isHidden, let textView = documentView as? NSTextView,
           let container = textView.textContainer {
            // The container is the text view's width less an inset on each side. Its width lags behind while the zoom
            // changes, so a margin measured from it would make the clip view's width swing back and forth.
            let right = 2 * textView.textContainerInset.width - textView.textContainerOrigin.x
            let margin = (right + container.lineFragmentPadding) * magnification
            let room = max(scroller.frame.width * magnification, scroller.frame.width - margin)
            contentView.setFrameSize(NSSize(width: bounds.width - room, height: contentView.frame.height))
        }
        // The text fills the width that shows, at the clip view's origin. Resizing the clip view moves the text view,
        // which has no autoresizing.
        let width = contentView.bounds.width
        if documentView.frame.origin != .zero || abs(documentView.frame.width - width) > 0.01 {
            documentView.frame = NSRect(x: 0, y: 0, width: width, height: documentView.frame.height)
        }
        // The clip view centers a document smaller than itself for a moment while the zoom changes.
        if contentView.bounds.minX != 0 || contentView.bounds.minY < 0 {
            contentView.scroll(to: NSPoint(x: 0, y: max(contentView.bounds.minY, 0)))
            reflectScrolledClipView(contentView)
        }
    }
}
