import AppKit
import VaultKit

/// Where the fold controls go, in text container coordinates, from how the lines were laid out.
nonisolated extension LiveLayoutManager {
    /// Whether a fold hides the character at `index`. Code fences and the frontmatter fold the same way.
    func isFolded(at index: Int) -> Bool {
        guard let storage = textStorage, index < storage.length else { return false }
        return storage.attribute(.liveHidden, at: index, effectiveRange: nil) as? Int == LiveHidden.folded.rawValue
    }

    /// The chevron that folds `block`, a heading or a list item: left of its first line's text, and for a bullet or
    /// a task left of the bullet or checkbox too. A numbered item's number shows, so the chevron goes before it.
    func foldChevronRect(for block: LivePreview.Block) -> NSRect? {
        guard let marker = markerRect(for: block) else { return nil }
        switch block.kind {
        case .bullet, .task:
            return marker.offsetBy(dx: -marker.width - 2, dy: 0)
        case .ordered:
            guard let first = firstVisibleGlyph(onLine: block.range) else { return nil }
            let line = lineFragmentRect(forGlyphAt: first, effectiveRange: nil)
            return NSRect(x: line.minX + location(forGlyphAt: first).x - marker.width - 4, y: marker.minY, width: marker.width, height: marker.height)
        default:
            return marker
        }
    }

    /// A zero-width rect at the end of what shows of `line`, as tall as the text of its last line fragment. For a
    /// line where nothing shows, at its start.
    func endOfVisibleText(onLine line: NSRange) -> NSRect? {
        guard let storage = textStorage, let container = textContainers.first, line.location < storage.length else { return nil }
        let contentEnd = FoldRanges.lineContentEnd(line, in: storage.mutableString)
        var last = contentEnd - 1
        while last >= line.location, storage.attribute(.liveHidden, at: last, effectiveRange: nil) != nil {
            last -= 1
        }
        let glyph = glyphIndexForCharacter(at: max(last, line.location))
        guard glyph < numberOfGlyphs else { return nil }
        let bounds = boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container)
        let fragment = lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        // A heading's spacing before it, or an inline widget, sits above its text, and the line's spacing under it.
        let font = storage.attribute(.font, at: max(last, line.location), effectiveRange: nil) as? NSFont
            ?? NSFont.systemFont(ofSize: Typography.bodySize)
        let above = widgetGrowth(atGlyph: glyph, font: font)
        let textHeight = max(fragment.height - above - Typography.lineSpacing, 0)
        return NSRect(x: last >= line.location ? bounds.maxX : bounds.minX, y: fragment.minY + above, width: 0, height: textHeight)
    }

    /// The first glyph of `line` that isn't hidden syntax.
    private func firstVisibleGlyph(onLine line: NSRange) -> Int? {
        guard let storage = textStorage else { return nil }
        var index = line.location
        let end = min(NSMaxRange(line), storage.length)
        while index < end, storage.attribute(.liveHidden, at: index, effectiveRange: nil) != nil {
            index += 1
        }
        guard index < end else { return nil }
        let glyph = glyphIndexForCharacter(at: index)
        return glyph < numberOfGlyphs ? glyph : nil
    }
}
