import Foundation

extension ReadingModel {
    /// The zero-based line of `note` where the block that `^id` names ends, for a `#^id` link or canvas card.
    ///
    /// The id ends the block's last line, as in `Some text ^id`. After a list, quote, callout or table,
    /// Obsidian writes it alone on a line of its own with a blank line before it, and then it names the block
    /// above. `nil` when no line holds the id, or only a line inside a code block.
    public static func line(ofBlockID id: String, in note: String) -> Int? {
        let lines = note.split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        let marker = "^" + id
        guard let markerLine = lines.firstIndex(where: { $0 == marker || $0.hasSuffix(" " + marker) }),
              let markerBlock = blockIndex(containingLine: markerLine, in: note) else { return nil }

        let blocks = blocks(for: note)
        if blocks.indices.contains(markerBlock), case .code = blocks[markerBlock] {
            return nil
        }
        if lines[markerLine] == marker, markerLine > 0, lines[markerLine - 1].isEmpty,
           let above = lines[..<markerLine].lastIndex(where: { !$0.isEmpty }) {
            return above
        }
        return markerLine
    }

    /// The index in `blocks(for:)` of the top-level block that `^id` names.
    public static func blockIndex(ofBlockID id: String, in note: String) -> Int? {
        line(ofBlockID: id, in: note).flatMap { blockIndex(containingLine: $0, in: note) }
    }
}
