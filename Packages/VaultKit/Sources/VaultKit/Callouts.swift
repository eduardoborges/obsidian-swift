import Foundation

/// The sign after a callout's type, which makes it foldable: `[!tip]+` starts open and `[!tip]-` starts folded, each
/// time the note opens. Folding it never changes the sign.
public enum CalloutFold: String, Equatable, Sendable {
    case open = "+"
    case folded = "-"
}
