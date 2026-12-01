import AppKit
import VaultKit

/// What the editor draws beside the text, after the vault's Line numbers and Indentation guides settings.
nonisolated struct GutterOptions: Equatable {
    var showsLineNumbers = false
    var showsIndentGuides = true
}

nonisolated extension LiveLayoutManager {
    /// How far right of a line's number its text starts, which leaves room for the fold chevrons between them.
    static let lineNumberGap: CGFloat = 26

    /// Each line's number left of its first line fragment, counting lines as the note's text has them, so a folded
    /// or hidden line leaves a gap in the numbers.
    func drawLineNumbers(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        guard let storage = textStorage, storage.length > 0 else { return }
        let text = storage.mutableString
        let starts = lineStarts
        let font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.tertiaryLabelColor]

        func draw(_ number: Int, baseline: CGFloat) {
            let label = NSAttributedString(string: "\(number)", attributes: attributes)
            let x = origin.x - Self.lineNumberGap - label.size().width
            label.draw(at: NSPoint(x: x, y: baseline - font.ascender))
        }

        enumerateLineFragments(forGlyphRange: glyphsToShow) { rect, _, _, glyphs, _ in
            guard rect.height > 0 else { return }
            let character = self.characterIndexForGlyph(at: glyphs.location)
            guard character == 0 || Self.endsLine(text.character(at: character - 1)) else { return }
            // An empty line's break glyph sits at the bottom of its fragment, so its number goes on the font's
            // default baseline instead.
            let offset = if Self.endsLine(text.character(at: character)),
                            let lineFont = storage.attribute(.font, at: character, effectiveRange: nil) as? NSFont {
                self.defaultBaselineOffset(for: lineFont)
            } else {
                self.location(forGlyphAt: glyphs.location).y
            }
            let baseline = rect.minY + offset + origin.y
            draw(Self.line(at: character, in: starts) + 1, baseline: baseline)
        }
        // The empty line after a last line break has a fragment of its own.
        let extra = extraLineFragmentRect
        if extraLineFragmentTextContainer != nil, extra.height > 0, NSMaxRange(glyphsToShow) >= numberOfGlyphs {
            draw(starts.count, baseline: extra.minY + origin.y + typography.bodyFont.ascender)
        }
    }

    /// Where each line of the text starts, worked out again after the text changes.
    private var lineStarts: [Int] {
        if let cachedLineStarts { return cachedLineStarts }
        guard let text = textStorage?.mutableString else { return [0] }
        var starts = [0]
        for index in 0..<text.length {
            let character = text.character(at: index)
            if character == 0x0A || (character == 0x0D && (index + 1 == text.length || text.character(at: index + 1) != 0x0A)) {
                starts.append(index + 1)
            }
        }
        cachedLineStarts = starts
        return starts
    }

    /// A thin line under each bullet that has items nested under it, beside those items, as Obsidian draws them.
    func drawIndentGuides(for blocks: [LivePreview.Block], glyphsToShow: NSRange, at origin: NSPoint) {
        guard let storage = textStorage, let container = textContainers.first else { return }
        NSColor.separatorColor.setFill()
        for block in blocks where block.depth > 0 && !isFolded(at: block.range.location) {
            switch block.kind {
            case .bullet, .ordered, .task: break
            default: continue
            }
            let glyphs = glyphRange(forCharacterRange: block.range, actualCharacterRange: nil)
            guard NSIntersectionRange(glyphs, glyphsToShow).length > 0,
                  let style = storage.attribute(.paragraphStyle, at: block.range.location, effectiveRange: nil) as? NSParagraphStyle else { continue }
            var lines: NSRect?
            enumerateLineFragments(forGlyphRange: glyphs) { rect, _, _, _, _ in
                guard rect.height > 0 else { return }
                lines = lines.map { $0.union(rect) } ?? rect
            }
            guard let lines else { continue }
            // At 15-point text a bullet's center is 16 points left of its item's text, and each level is one list
            // indent further in.
            let textStart = style.headIndent + container.lineFragmentPadding
            for level in 0..<block.depth {
                let x = textStart - CGFloat(block.depth - level) * LiveStyles.listIndent(typography) - typography.scaled(16)
                NSRect(x: origin.x + x, y: origin.y + lines.minY, width: 1, height: lines.height).fill()
            }
        }
    }

    /// The zero-based line `index` is on, out of `starts`, where each line starts.
    private static func line(at index: Int, in starts: [Int]) -> Int {
        var low = 0
        var high = starts.count - 1
        while low < high {
            let middle = (low + high + 1) / 2
            if starts[middle] <= index { low = middle } else { high = middle - 1 }
        }
        return low
    }

    /// Lines end at LF, CR and CRLF, as cmark and Obsidian count them.
    private static func endsLine(_ character: unichar) -> Bool {
        character == 0x0A || character == 0x0D
    }
}
