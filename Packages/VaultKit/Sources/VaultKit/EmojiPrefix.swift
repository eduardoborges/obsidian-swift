/// Folder names in a vault often start with an emoji, as in `🏠 Pessoal`, and the emoji can stand in for
/// the folder icon.
public enum EmojiPrefix {
    /// `🏠 Pessoal` becomes `🏠` and `Pessoal`. A name that doesn't start with an emoji, or is only an
    /// emoji, gives `nil`.
    public static func split(_ name: String) -> (emoji: String, rest: String)? {
        guard let first = name.first, isEmoji(first) else { return nil }
        let rest = name.dropFirst().drop(while: \.isWhitespace)
        guard !rest.isEmpty else { return nil }
        return (String(first), String(rest))
    }

    /// Unicode counts digits, `#` and `©` as emoji too. Alone they only count with the emoji style:
    /// a keycap, or U+FE0F after them.
    static func isEmoji(_ character: Character) -> Bool {
        guard let first = character.unicodeScalars.first, first.properties.isEmoji else { return false }
        return first.properties.isEmojiPresentation || character.unicodeScalars.count > 1
    }
}
