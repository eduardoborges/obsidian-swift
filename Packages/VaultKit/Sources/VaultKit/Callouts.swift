import Foundation

/// The sign after a callout's type, which makes it foldable: `[!tip]+` starts open and `[!tip]-` starts folded, each
/// time the note opens. Folding it never changes the sign.
public enum CalloutFold: String, Equatable, Sendable {
    case open = "+"
    case folded = "-"
}

/// Changing a callout's type, as Obsidian's Callout Type menu does: only the word between `[!` and `]` changes, so
/// the sign, the title and the body stay as they are.
public enum CalloutType {
    /// The types the menu lists, in Obsidian's order.
    public static let menu = [
        "note", "abstract", "info", "todo", "tip", "success", "question", "warning", "failure", "danger", "bug", "example", "quote",
    ]

    /// The innermost callout of `blocks`, the blocks of `text`, whose lines hold `location`, up to the end of the last
    /// line's text. The start of the line after a callout isn't in it.
    public static func callout(at location: Int, in blocks: [LivePreview.Block], text: NSString) -> LivePreview.Block? {
        blocks.last { block in
            guard case .callout = block.kind, NSMaxRange(block.range) <= text.length else { return false }
            return location >= block.range.location && location <= FoldRanges.lineContentEnd(block.range, in: text)
        }
    }

    /// The edit that makes `callout`, a callout block of `text`, one of `type`. Nil when it already is.
    public static func edit(setting type: String, of callout: LivePreview.Block, in text: NSString) -> TextEdit? {
        guard NSMaxRange(callout.markerRange) <= text.length else { return nil }
        let marker = text.substring(with: callout.markerRange)
        guard let match = marker.firstMatch(of: /\[!(?<type>[^\]]+)\]/) else { return nil }
        let current = NSRange(match.output.type.startIndex..<match.output.type.endIndex, in: marker)
        guard String(match.output.type) != type else { return nil }
        return TextEdit(range: NSRange(location: callout.markerRange.location + current.location, length: current.length), replacement: type)
    }

    /// The edit that makes the callout starting on a zero-based line of `text`, as reading view knows it, one of `type`.
    public static func edit(setting type: String, ofCalloutOnLine line: Int, in text: String) -> TextEdit? {
        let nsText = text as NSString
        guard let start = NoteLines.location(ofLine: line, in: nsText) else { return nil }
        let lineRange = nsText.lineRange(for: NSRange(location: start, length: 0))
        let callout = LivePreview.analyze(text).blocks.last { block in
            guard case .callout = block.kind else { return false }
            return NSLocationInRange(block.range.location, lineRange)
        }
        return callout.flatMap { edit(setting: type, of: $0, in: nsText) }
    }
}
