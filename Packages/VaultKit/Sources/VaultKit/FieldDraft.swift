/// The text in one of the properties panel's fields. It follows the note's value until someone types in it, and
/// it is written only when it holds typing. So a change that arrives under a field nobody touched, from disk or
/// from Undo, shows in the field and isn't written back over when the field loses the keyboard.
public struct FieldDraft: Equatable, Sendable {
    public private(set) var text: String
    /// The note's value, as the field shows it.
    private var value: String
    private var isEdited = false

    public init(_ value: String) {
        text = value
        self.value = value
    }

    public mutating func edit(_ text: String) {
        self.text = text
        isEdited = text != value
    }

    public mutating func valueChanged(to value: String) {
        self.value = value
        isEdited = isEdited && text != value
        if !isEdited { text = value }
    }

    /// The text to write, or nil when nobody typed anything new since the last time.
    public mutating func commit() -> String? {
        guard isEdited else { return nil }
        isEdited = false
        return text
    }

    /// Esc: back to the note's value.
    public mutating func revert() {
        text = value
        isEdited = false
    }
}
