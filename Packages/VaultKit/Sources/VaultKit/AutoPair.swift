import Foundation

extension EditingRules {
    /// Obsidian's Auto pair brackets and Auto pair Markdown syntax settings.
    public struct Pairing: Equatable, Sendable {
        /// `(`, `[`, `{` and quotes.
        public var brackets: Bool
        /// `*`, `_` and `` ` ``, and `~` and `=` around a selection.
        public var markdown: Bool

        public init(brackets: Bool, markdown: Bool) {
            self.brackets = brackets
            self.markdown = markdown
        }

        public init(_ settings: AppSettings) {
            self.init(brackets: settings.autoPairBrackets, markdown: settings.autoPairMarkdown)
        }

        public static let off = Pairing(brackets: false, markdown: false)

        /// The closer for an opener this pairing types or wraps with.
        func closer(for character: Character, wrapping: Bool) -> Character? {
            switch character {
            case "(" where brackets: ")"
            case "[" where brackets: "]"
            case "{" where brackets: "}"
            case "\"" where brackets, "'" where brackets: character
            case "*" where markdown, "_" where markdown, "`" where markdown: character
            // Common in plain text ("a = b", "~5 min"), so only a selection gets them.
            case "~" where markdown && wrapping, "=" where markdown && wrapping: character
            default: nil
            }
        }
    }

    /// What typing one character does with Auto pair on, as in Obsidian's editor, or nil for the text view to type
    /// it as usual.
    ///
    /// - Over a selection, an opener wraps it and keeps it selected, so `[` typed twice makes a link and `*` twice
    ///   makes it bold.
    /// - An opener types its closer after the caret, where only spaces, the line's end or closing punctuation follow.
    ///   A quote, `*` or `_` right after a letter or digit doesn't, so `don't` and `snake_case` type as written.
    /// - A closer typed in front of the same closer steps over it.
    /// - `*`, `_` or `` ` `` typed in an empty pair of the same makes it one longer on each side, so `**` gives
    ///   `**|**`. A third `` ` `` gives a fence's ``` with nothing after it.
    /// - A space typed in an empty `*` or `_` pair drops the closer, so `* ` starts a list and `a * b` stays as typed.
    public static func typing(_ typed: String, in text: String, selection: NSRange, pairing: Pairing) -> TextChange? {
        guard typed.count == 1, let key = typed.first else { return nil }
        let nsText = text as NSString
        guard NSMaxRange(selection) <= nsText.length else { return nil }

        if selection.length > 0 {
            guard let closer = pairing.closer(for: key, wrapping: true) else { return nil }
            let selected = nsText.substring(with: selection)
            let edit = TextEdit(range: selection, replacement: typed + selected + String(closer))
            return TextChange(edits: [edit], selection: NSRange(location: selection.location + 1, length: selection.length))
        }

        let caret = selection.location
        let next = caret < nsText.length ? character(at: caret, in: nsText) : nil
        let previous = caret > 0 ? character(before: caret, in: nsText) : nil

        if key == " ", pairing.markdown, let symbol = next, symbol == "*" || symbol == "_",
           let pair = emptyPair(of: symbol, at: caret, in: nsText) {
            let edit = TextEdit(range: NSRange(location: caret, length: pair), replacement: " ")
            return TextChange(edits: [edit], selection: NSRange(location: caret + 1, length: 0))
        }

        if pairing.markdown, key == "*" || key == "_" || key == "`" {
            if let pair = emptyPair(of: key, at: caret, in: nsText) {
                if key == "`", pair == 2 {
                    let edit = TextEdit(range: NSRange(location: caret, length: pair), replacement: typed)
                    return TextChange(edits: [edit], selection: NSRange(location: caret + 1, length: 0))
                }
                guard pair < 3 else { return nil }
                return insertion(typed + typed, at: caret, caretOffset: 1)
            }
            if next == key, let previous, !previous.isWhitespace {
                return TextChange(edits: [], selection: NSRange(location: caret + 1, length: 0))
            }
            // Looks past earlier `*`s, so the second `*` of `un**` or `2**` also counts as following a word.
            var runStart = caret
            while runStart > 0, character(before: runStart, in: nsText) == key { runStart -= 1 }
            guard !isWordCharacter(character(before: runStart, in: nsText)), closesAfter(next) else { return nil }
            return insertion(typed + typed, at: caret, caretOffset: 1)
        }

        if pairing.brackets, ")]}\"'".contains(key), next == key {
            return TextChange(edits: [], selection: NSRange(location: caret + 1, length: 0))
        }
        guard let closer = pairing.closer(for: key, wrapping: false), closesAfter(next) else { return nil }
        if key == "\"" || key == "'", isWordCharacter(previous) || previous == key {
            return nil
        }
        return insertion(typed + String(closer), at: caret, caretOffset: 1)
    }

    /// What committing a composition does with Auto pair on, as when a dead key's quote or backtick goes in: the
    /// character pairs or wraps as if it were typed onto the text and selection from before the composition. `marked`
    /// is the composition's text in `text`, and `replaced` is the selection it took the place of. The change is one
    /// edit covering the marked text, or nil for the text view to commit it as usual.
    public static func committing(_ typed: String, over marked: NSRange, replacing replaced: String, in text: String, pairing: Pairing) -> TextChange? {
        let nsText = text as NSString
        guard NSMaxRange(marked) <= nsText.length else { return nil }
        let before = nsText.replacingCharacters(in: marked, with: replaced)
        let selection = NSRange(location: marked.location, length: (replaced as NSString).length)
        guard let change = typing(typed, in: before, selection: selection, pairing: pairing) else { return nil }
        // Spans every edit and the selection, counted in `before`.
        let start = change.edits.map(\.range.location).reduce(selection.location, min)
        let end = change.edits.map { NSMaxRange($0.range) }.reduce(NSMaxRange(selection), max)
        let after = TextEdit.applying(change.edits, to: before) as NSString
        let growth = after.length - (before as NSString).length
        let replacement = after.substring(with: NSRange(location: start, length: end - start + growth))
        let range = NSRange(location: start, length: end - start + marked.length - selection.length)
        return TextChange(edits: [TextEdit(range: range, replacement: replacement)], selection: change.selection)
    }

    /// Backspace between an opener and its closer, as right after typing the opener, deletes both.
    public static func deletePair(in text: String, at caret: Int, pairing: Pairing) -> TextChange? {
        let nsText = text as NSString
        guard caret > 0, caret < nsText.length,
              let opener = character(before: caret, in: nsText), let next = character(at: caret, in: nsText),
              let closer = pairing.closer(for: opener, wrapping: false), closer == next else { return nil }
        let edit = TextEdit(range: NSRange(location: caret - 1, length: 2), replacement: "")
        return TextChange(edits: [edit], selection: NSRange(location: caret - 1, length: 0))
    }

    private static func insertion(_ text: String, at caret: Int, caretOffset: Int) -> TextChange {
        TextChange(edits: [TextEdit(range: NSRange(location: caret, length: 0), replacement: text)], selection: NSRange(location: caret + caretOffset, length: 0))
    }

    /// How many of `symbol` sit on each side of the caret, when the same number does and nothing but spaces or the
    /// line's start comes before them, as in `**|**`.
    private static func emptyPair(of symbol: Character, at caret: Int, in text: NSString) -> Int? {
        var before = 0
        while caret - before > 0, character(before: caret - before, in: text) == symbol { before += 1 }
        var after = 0
        while caret + after < text.length, character(at: caret + after, in: text) == symbol { after += 1 }
        guard before > 0, before == after else { return nil }
        let outside = caret - before > 0 ? character(before: caret - before, in: text) : nil
        return isWordCharacter(outside) ? nil : before
    }

    /// Whether a closer can go in front of `next`: nothing, a space or closing punctuation.
    private static func closesAfter(_ next: Character?) -> Bool {
        guard let next else { return true }
        return next.isWhitespace || ")]}:;>.,!?".contains(next)
    }

    private static func isWordCharacter(_ character: Character?) -> Bool {
        guard let character else { return false }
        return character.isLetter || character.isNumber || character == "_"
    }

    private static func character(at location: Int, in text: NSString) -> Character? {
        guard location < text.length else { return nil }
        return text.substring(with: text.rangeOfComposedCharacterSequence(at: location)).first
    }

    private static func character(before location: Int, in text: NSString) -> Character? {
        guard location > 0 else { return nil }
        return text.substring(with: text.rangeOfComposedCharacterSequence(at: location - 1)).first
    }
}
