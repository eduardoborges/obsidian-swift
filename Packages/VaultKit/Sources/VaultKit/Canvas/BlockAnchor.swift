import Foundation

extension ReadingModel {
    /// The zero-based line of `note` where the block that `^id` names ends, for a `#^id` link or canvas card.
    ///
    /// The id ends the block's last line, as in `Some text ^id`. After a list, quote, callout or table,
    /// Obsidian writes it alone on a line of its own with a blank line before it, and then it names the block
    /// above. `nil` when no line holds the id, or only a line inside a code block. `AnchorLocator` finds the
    /// block, so a canvas card lands where a link to the same block does.
    public static func line(ofBlockID id: String, in note: String) -> Int? {
        guard let anchor = AnchorLocator.locate(.block(id), in: note) else { return nil }
        return anchor.line + note[anchor.range].filter(\.isLineBreak).count
    }

    /// The index in `blocks(for:)` of the top-level block that `^id` names.
    public static func blockIndex(ofBlockID id: String, in note: String) -> Int? {
        line(ofBlockID: id, in: note).flatMap { blockIndex(containingLine: $0, in: note) }
    }
}
