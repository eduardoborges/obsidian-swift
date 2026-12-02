import AppKit
import VaultKit

nonisolated extension LiveLayoutManager {
    /// The type a callout with no title shows where the title would be, in title case, as reading view shows it.
    /// Nil for a callout with a title.
    func calloutPlaceholder(for block: LivePreview.Block) -> NSAttributedString? {
        guard case .callout(let kind, _) = block.kind, let text = textStorage?.mutableString,
              NSMaxRange(block.range) <= text.length else { return nil }
        let titleLine = text.lineRange(for: NSRange(location: block.range.location, length: 0))
        var contentsEnd = 0
        text.getLineStart(nil, end: nil, contentsEnd: &contentsEnd, for: titleLine)
        let titleStart = min(NSMaxRange(block.markerRange), contentsEnd)
        let title = text.substring(with: NSRange(location: titleStart, length: contentsEnd - titleStart))
        guard title.allSatisfy(\.isWhitespace) else { return nil }
        return NSAttributedString(string: kind.capitalized, attributes: [
            .font: NSFont.systemFont(ofSize: typography.bodySize, weight: .semibold),
            .foregroundColor: CalloutAppearance(kind: kind).color,
        ])
    }
}
