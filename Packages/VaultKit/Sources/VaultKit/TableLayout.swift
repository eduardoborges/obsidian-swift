import Foundation

/// How the editor's table shares out its width, the way a browser lays out the HTML table Obsidian draws: columns
/// wrap their text at spaces when the page is short of room, but never get narrower than their longest word, so a
/// table that still doesn't fit scrolls sideways.
public enum TableLayout {
    /// The width of each column for a table drawn in `available` points, from the narrowest each column can get
    /// without breaking a word and its width with no line wrapping. When every column fits at its full width, each
    /// gets that width. When not even the narrowest widths fit, each column gets its narrowest and the table is wider
    /// than `available`. In between, each starts at its narrowest and gets a share of the room left in proportion to
    /// how much wider it wants to be.
    public static func columnWidths(narrowest: [CGFloat], widest: [CGFloat], fitting available: CGFloat) -> [CGFloat] {
        // Whole points, rounded up, so a share rounded down never cuts into a word.
        let narrowest = narrowest.map { $0.rounded(.up) }
        let widest = zip(widest, narrowest).map { max($0.rounded(.up), $1) }
        let widestTotal = widest.reduce(0, +)
        guard widestTotal > available else { return widest }
        let narrowestTotal = narrowest.reduce(0, +)
        guard narrowestTotal < available else { return narrowest }
        let share = (available - narrowestTotal) / (widestTotal - narrowestTotal)
        return narrowest.indices.map { (narrowest[$0] + (widest[$0] - narrowest[$0]) * share).rounded(.down) }
    }

    /// The pieces of `text` that a line can't break inside, by Unicode's line breaking rules, as the text system
    /// wraps lines: a word, a URL up to each `/`, a number with its dashes, each Chinese or Japanese character. The
    /// spaces that end a piece hang past the line's end, so they're left out. The ranges count UTF-16 units.
    public static func unbreakablePieces(of text: String) -> [NSRange] {
        let string = text as NSString
        let tokenizer = CFStringTokenizerCreate(
            nil, text as CFString, CFRange(location: 0, length: string.length), kCFStringTokenizerUnitLineBreak, nil
        )
        var pieces: [NSRange] = []
        while !CFStringTokenizerAdvanceToNextToken(tokenizer).isEmpty {
            let token = CFStringTokenizerGetCurrentTokenRange(tokenizer)
            var range = NSRange(location: token.location, length: token.length)
            while range.length > 0, CharacterSet.whitespacesAndNewlines.contains(UnicodeScalar(string.character(at: NSMaxRange(range) - 1)) ?? "x") {
                range.length -= 1
            }
            if range.length > 0 {
                pieces.append(range)
            }
        }
        return pieces
    }
}
