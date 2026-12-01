import Foundation

/// What a note's folded headings hide in reading view: each one's section, the top-level blocks up to the next
/// heading of the same or a higher level, as in the editor.
public enum ReadingFolding {
    /// The indices of the top-level `blocks` hidden under a heading whose line, from `lines`, is in `folded`.
    public static func hiddenBlocks(_ blocks: [Block], lines: [Int], folded: Set<Int>) -> IndexSet {
        sections(of: blocks, lines: lines)
            .filter { folded.contains($0.line) }
            .reduce(into: IndexSet()) { hidden, section in hidden.insert(integersIn: section.body) }
    }

    /// The lines of the folded headings that hide the top-level block at `index`, outermost first.
    public static func headings(hiding index: Int, in blocks: [Block], lines: [Int], folded: Set<Int>) -> [Int] {
        sections(of: blocks, lines: lines)
            .filter { folded.contains($0.line) && $0.body.contains(index) }
            .map(\.line)
    }

    /// Each top-level heading's line and the blocks of its section, in the order of the note. The footnotes at the
    /// end belong to the whole note, so the last section stops before them.
    private static func sections(of blocks: [Block], lines: [Int]) -> [(line: Int, body: Range<Int>)] {
        let headings = blocks.indices.compactMap { index in level(of: blocks[index]).map { (index, $0) } }
        let noteEnd = if case .footnotes? = blocks.last { blocks.count - 1 } else { blocks.count }
        return headings.enumerated().compactMap { position, heading in
            guard heading.0 < lines.count else { return nil }
            let end = headings[(position + 1)...].first { $0.1 <= heading.1 }?.0 ?? noteEnd
            return (lines[heading.0], (heading.0 + 1)..<end)
        }
    }

    private static func level(of block: Block) -> Int? {
        switch block {
        case .heading(let level, _): level
        case .anchored(_, let block): level(of: block)
        default: nil
        }
    }
}
