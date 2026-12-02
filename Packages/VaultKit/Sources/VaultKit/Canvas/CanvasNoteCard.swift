import Foundation

/// What a canvas card for a note shows. As in Obsidian, a card narrowed to a heading or block shows only that part,
/// cut out the same way an embed cuts it.
public enum CanvasNoteCard: Equatable, Sendable {
    case blocks([Block])
    /// The note has no such heading or block.
    case missing(LinkSubpath)

    /// `subpath` is the card's subpath as the canvas file writes it, like `#Plan#Week 1` or `#^id`. With no subpath,
    /// or one that names nothing like `#`, the card shows the whole note.
    public init(note text: String, subpath: String?, strictLineBreaks: Bool = false) {
        guard let part = subpath.flatMap({ LinkSubpath($0) }) else {
            self = .blocks(ReadingModel.blocks(for: text, strictLineBreaks: strictLineBreaks))
            return
        }
        guard let section = NoteSections.section(part, in: text) else {
            self = .missing(part)
            return
        }
        self = .blocks(ReadingModel.blocks(for: section.markdown, strictLineBreaks: strictLineBreaks))
    }
}
