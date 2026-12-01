import AppKit
import VaultKit

/// Reads and restores a note's place in either editor. The visual one runs on TextKit 1, the source one on TextKit 2,
/// and asking a TextKit 2 view for its `layoutManager` switches it to TextKit 1, so this checks `textLayoutManager`
/// first.
extension NSTextView {
    /// The line at the top of what shows, below the toolbar, and the selection. Nil once the view has left its window.
    var notePlace: NotePlace? {
        guard window != nil, let clip = enclosingScrollView?.contentView else { return nil }
        let text = string as NSString
        let top = convert(NSPoint(x: 0, y: clip.bounds.minY + clip.contentInsets.top), from: clip).y
        return NotePlace(topLine: topLine(at: top, in: text), selection: NotePlace.Selection(selectedRange(), in: text))
    }

    /// Scrolls the line `topLine` names to the top of what shows, and keeps it there while embeds above it get their
    /// heights. A text view for a note that has just opened has no window or width yet, so this waits a moment for
    /// them, as `show` does. `done` runs once the view is there, or has given up.
    func scroll(toTopLine topLine: Double, attemptsLeft: Int = 10, done: @escaping () -> Void) {
        guard window != nil, bounds.width > 0 else {
            guard attemptsLeft > 0 else { return done() }
            Task {
                try? await Task.sleep(for: .milliseconds(50))
                scroll(toTopLine: topLine, attemptsLeft: attemptsLeft - 1, done: done)
            }
            return
        }
        scrollToTop(at: y(ofTopLine: topLine), margin: 0)
        holdAtTop(margin: 0) { [weak self] in self?.y(ofTopLine: topLine) }
        done()
    }

    /// The line drawn at `y`, in the view's coordinates, plus the fraction of that line above `y`. Above the first
    /// line that shows, where the properties are, it's 0, the top of the note.
    private func topLine(at y: CGFloat, in text: NSString) -> Double {
        guard let line = line(at: y, in: text), let span = span(ofLine: line, in: text), y >= span.minY else { return 0 }
        let fraction = span.height > 0 ? min((y - span.minY) / span.height, 1) : 0
        return Double(line) + fraction
    }

    private func y(ofTopLine topLine: Double) -> CGFloat {
        let text = string as NSString
        let line = min(Int(topLine), NoteLines.count(in: text) - 1)
        guard topLine > 0, let span = span(ofLine: line, in: text) else { return 0 }
        return span.minY + span.height * min(topLine - Double(line), 1)
    }

    /// The zero-based line drawn at `y`.
    private func line(at y: CGFloat, in text: NSString) -> Int? {
        let point = CGPoint(x: 0, y: y - textContainerOrigin.y)
        let location: Int
        if let textLayoutManager {
            guard let content = textLayoutManager.textContentManager,
                  let fragment = textLayoutManager.textLayoutFragment(for: point) else { return nil }
            location = content.offset(from: content.documentRange.location, to: fragment.rangeInElement.location)
        } else if let layoutManager, let textContainer {
            location = layoutManager.characterIndexForGlyph(at: layoutManager.glyphIndex(for: point, in: textContainer))
        } else {
            return nil
        }
        return NoteLines.lines(at: [location], in: text)[0]
    }

    /// The top of `line` and the height of all the lines it wraps onto, in the view's coordinates.
    private func span(ofLine line: Int, in text: NSString) -> (minY: CGFloat, height: CGFloat)? {
        guard let start = NoteLines.location(ofLine: line, in: text) else { return nil }
        if let textLayoutManager {
            // TextKit 2 lays out only around what shows, so the lines above get their real heights first.
            guard let content = textLayoutManager.textContentManager,
                  let location = content.location(content.documentRange.location, offsetBy: start),
                  let above = NSTextRange(location: content.documentRange.location, end: location) else { return nil }
            textLayoutManager.ensureLayout(for: above)
            guard let fragment = textLayoutManager.textLayoutFragment(for: location) else { return nil }
            let frame = fragment.layoutFragmentFrame
            return (frame.minY + textContainerOrigin.y, frame.height)
        }
        guard let layoutManager else { return nil }
        let paragraph = text.lineRange(for: NSRange(location: start, length: 0))
        layoutManager.ensureLayout(forCharacterRange: NSRange(location: 0, length: NSMaxRange(paragraph)))
        let glyphs = layoutManager.glyphRange(forCharacterRange: paragraph, actualCharacterRange: nil)
        guard glyphs.length > 0 else {
            // The empty line after a final line break.
            let extra = layoutManager.extraLineFragmentRect
            return (extra.minY + textContainerOrigin.y, extra.height)
        }
        let first = layoutManager.lineFragmentRect(forGlyphAt: glyphs.location, effectiveRange: nil)
        let last = layoutManager.lineFragmentRect(forGlyphAt: NSMaxRange(glyphs) - 1, effectiveRange: nil)
        return (first.minY + textContainerOrigin.y, last.maxY - first.minY)
    }
}
