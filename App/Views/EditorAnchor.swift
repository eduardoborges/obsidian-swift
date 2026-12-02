import AppKit
import VaultKit

/// Where an editor goes once a link opens its note: the lines of a heading or block, or the note's top. Back and
/// Forward bring back a place instead.
struct EditorAnchor: Equatable {
    /// In UTF-16 units. Nil for the top of the note.
    let range: NSRange?
    let takesFocus: Bool
    /// Wins over `range`.
    let place: NotePlace?

    /// `anchor` found in `text`. A heading or block the note doesn't have leaves it at the top.
    init(_ anchor: NoteAnchor, in text: String) {
        range = (anchor.line.flatMap { AnchorLocator.locate(headingOnLine: $0, in: text) }
            ?? anchor.subpath.flatMap { AnchorLocator.locate($0, in: text) })
            .map { NSRange($0.range, in: text) }
        takesFocus = anchor.takesFocus
        place = anchor.place
    }
}

extension LiveTextView {
    /// Puts the first line of `range` at the top of the view, below the toolbar, with the caret on it, and
    /// flashes the lines. Nil scrolls to the top of the note. A text view for a note that has just opened has
    /// no window or width yet, so this waits a moment for them, as `reveal` does.
    func show(_ anchor: EditorAnchor, attemptsLeft: Int = 10) {
        guard window != nil, bounds.width > 0 else {
            guard attemptsLeft > 0 else { return }
            Task {
                try? await Task.sleep(for: .milliseconds(50))
                show(anchor, attemptsLeft: attemptsLeft - 1)
            }
            return
        }
        guard layoutManager != nil else { return }
        let length = (string as NSString).length
        // The note can be shorter than when the anchor was found.
        guard let found = anchor.range, found.location < length else {
            scrollToTop(at: 0, margin: 0)
            return
        }
        let range = NSRange(location: found.location, length: min(found.length, length - found.location))

        if anchor.takesFocus {
            window?.makeFirstResponder(self)
        }
        setSelectedRange(NSRange(location: range.location, length: 0))
        scrollToTop(at: lineTop(of: range), margin: 8)
        flash(range)
        holdAtTop(margin: 8) { [weak self] in self?.lineTop(of: range) }
    }

    /// Where the first line of `range` starts, in the text view's coordinates.
    private func lineTop(of range: NSRange) -> CGFloat {
        guard let layoutManager else { return 0 }
        layoutManager.ensureLayout(forCharacterRange: NSRange(location: 0, length: NSMaxRange(range)))
        let glyph = layoutManager.glyphIndexForCharacter(at: range.location)
        return layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minY + textContainerOrigin.y
    }

    /// Highlights `range` for a moment, as Obsidian flashes the line a link lands on. Temporary attributes
    /// leave the note's text and its styling alone.
    private func flash(_ range: NSRange) {
        guard let layoutManager else { return }
        let color = NSColor.findHighlightColor
        let fades = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        Task { [weak self, weak layoutManager] in
            let steps: [(alpha: CGFloat, delay: Duration)] = fades
                ? [(0.5, .milliseconds(700))] + (1...6).map { (0.5 - 0.08 * CGFloat($0), .milliseconds(50)) }
                : [(0.5, .milliseconds(1000))]
            for step in steps {
                guard let self, let layoutManager else { return }
                let current = self.clamped(range)
                layoutManager.removeTemporaryAttribute(.backgroundColor, forCharacterRange: current)
                layoutManager.addTemporaryAttribute(.backgroundColor, value: color.withAlphaComponent(step.alpha), forCharacterRange: current)
                try? await Task.sleep(for: step.delay)
            }
            guard let self, let layoutManager else { return }
            layoutManager.removeTemporaryAttribute(.backgroundColor, forCharacterRange: self.clamped(range))
        }
    }

    /// `range`, cut to the text as it is now, which can have changed during the flash.
    private func clamped(_ range: NSRange) -> NSRange {
        let length = (string as NSString).length
        let location = min(range.location, length)
        return NSRange(location: location, length: min(range.length, length - location))
    }
}

extension NSTextView {
    /// Scrolls so `y`, in the text view's coordinates, sits `margin` below the top of what shows. The text
    /// scrolls under the toolbar, which the clip view's top inset covers.
    func scrollToTop(at y: CGFloat, margin: CGFloat) {
        guard let scrollView = enclosingScrollView else { return }
        let clip = scrollView.contentView
        // The text view doesn't start at the clip view's zero.
        let top = clip.convert(NSPoint(x: 0, y: y), from: self).y - clip.contentInsets.top - margin
        let wanted = NSRect(origin: NSPoint(x: clip.bounds.minX, y: top), size: clip.bounds.size)
        clip.scroll(to: clip.constrainBoundsRect(wanted).origin)
        scrollView.reflectScrolledClipView(clip)
    }

    /// Embeds above the line get their height a moment after the note opens and push it down. For a second and a
    /// half, this scrolls the line `y` gives back to the top whenever that happens, and stops once the view scrolls
    /// some other way or the text changes.
    func holdAtTop(margin: CGFloat, _ y: @escaping () -> CGFloat?) {
        guard let clip = enclosingScrollView?.contentView, let length = textStorage?.length else { return }
        Task { [weak self, weak clip] in
            var origin = clip?.bounds.origin ?? .zero
            for _ in 0..<15 {
                try? await Task.sleep(for: .milliseconds(100))
                // The clip view can read back a fraction of a point off from where it was scrolled.
                guard let self, let clip, abs(clip.bounds.minY - origin.y) < 0.5, abs(clip.bounds.minX - origin.x) < 0.5,
                      self.textStorage?.length == length, let top = y() else { return }
                self.scrollToTop(at: top, margin: margin)
                origin = clip.bounds.origin
            }
        }
    }
}
