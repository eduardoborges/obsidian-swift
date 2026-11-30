import Foundation

/// A change to a note's text made outside an editor, as reading view's task boxes and properties panel make, kept for
/// Undo. Only the exact text it left can be taken back. After a link update from a rename or a reload from disk, an
/// offset into the old text points at something else, and the way back would write over it.
public struct TextRevision: Equatable, Sendable {
    public let before: String
    public let after: String

    public init(before: String, after: String) {
        self.before = before
        self.after = after
    }

    /// The revision `edit` makes to `text`.
    public init(_ edit: TextEdit, in text: String) {
        self.init(before: text, after: TextEdit.applying([edit], to: text))
    }

    /// The revision that takes this one back, when the note still holds the text this one left. Nil once the
    /// note has changed some other way.
    public func reversed(from current: String) -> TextRevision? {
        current == after ? TextRevision(before: after, after: before) : nil
    }
}
