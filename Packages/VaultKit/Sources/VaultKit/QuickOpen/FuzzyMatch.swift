import Foundation

/// A query's letters found in order in a text, as a quick switcher matches file names: `rda` finds
/// `Roteiro do app`. Case, accents and the spaces in the query don't count.
///
/// The score follows fzf's: every matched letter scores, letters at the start of a word and letters right
/// after the previous match score more, and skipped letters cost a little. Of all the ways the query fits
/// the text, the match keeps the one that scores best.
public struct FuzzyMatch: Equatable, Sendable {
    /// Only comparable with other matches of the same query. Higher is better.
    public let score: Int
    /// The matched characters, as offsets in `Character`s from the start of the text.
    public let positions: [Int]

    /// `nil` when the text doesn't hold the query's letters in order, or the query has none.
    public init?(_ query: String, in text: String) {
        self.init(FuzzyPattern(query), in: FuzzyText(text))
    }

    init?(_ pattern: FuzzyPattern, in text: FuzzyText) {
        let query = pattern.characters
        let target = text.characters
        guard !query.isEmpty, Self.isSubsequence(query, of: target) else { return nil }

        let rows = query.count
        let columns = target.count
        // The best score for query[row] matched at target[column], or `nil` where it can't be.
        var scores = [Int?](repeating: nil, count: rows * columns)
        // The column query[row - 1] sits at in that best match, to read the positions back.
        var previousColumns = [Int](repeating: -1, count: rows * columns)
        // The bonus a run of consecutive matches carries on, so a whole run scores like its first letter.
        var runBonuses = [Int](repeating: 0, count: rows * columns)

        for row in 0..<rows {
            // The best match of the previous row that leaves a gap before `column`, already less the gap's cost.
            var gap: (score: Int, column: Int)?
            for column in 0..<columns {
                let cell = row * columns + column
                if let current = gap {
                    gap = (current.score + Self.gapExtension, current.column)
                }
                if row > 0, column >= 2, let before = scores[cell - columns - 2], before + Self.gapStart > gap?.score ?? .min {
                    gap = (before + Self.gapStart, column - 2)
                }

                guard target[column] == query[row] else { continue }
                let bonus = text.bonuses[column]

                if row == 0 {
                    scores[cell] = Self.match + bonus * Self.firstLetterMultiplier
                    runBonuses[cell] = bonus
                    continue
                }

                var best: (score: Int, from: Int, runBonus: Int)?
                if column >= 1, let adjacent = scores[cell - columns - 1] {
                    let runBonus = max(bonus, runBonuses[cell - columns - 1], Self.consecutiveBonus)
                    best = (adjacent + Self.match + runBonus, column - 1, runBonus)
                }
                if let gap, best.map({ gap.score + Self.match + bonus > $0.score }) ?? true {
                    best = (gap.score + Self.match + bonus, gap.column, bonus)
                }
                if let best {
                    scores[cell] = best.score
                    previousColumns[cell] = best.from
                    runBonuses[cell] = best.runBonus
                }
            }
        }

        let lastRow = (rows - 1) * columns
        var end = -1
        var bestScore = Int.min
        for column in 0..<columns {
            if let score = scores[lastRow + column], score > bestScore {
                bestScore = score
                end = column
            }
        }

        var positions = [Int](repeating: 0, count: rows)
        var column = end
        for row in stride(from: rows - 1, through: 0, by: -1) {
            positions[row] = column
            column = previousColumns[row * columns + column]
        }
        score = bestScore
        self.positions = positions
    }

    /// Rules out most texts before the slower search for the best match.
    private static func isSubsequence(_ query: [Character], of target: [Character]) -> Bool {
        var remaining = query[...]
        for character in target where character == remaining.first {
            remaining = remaining.dropFirst()
            if remaining.isEmpty { return true }
        }
        return false
    }

    // fzf's values.
    static let match = 16
    static let gapStart = -3
    static let gapExtension = -1
    static let consecutiveBonus = 4
    static let firstLetterMultiplier = 2
}

/// A query ready to match: folded, without spaces.
struct FuzzyPattern: Sendable {
    let characters: [Character]

    init(_ query: String) {
        characters = query.filter { !$0.isWhitespace }.map(FuzzyText.fold)
    }
}

/// A text ready to match many queries: folded, with the bonus each of its characters earns.
struct FuzzyText: Sendable {
    let characters: [Character]
    let bonuses: [Int]
    /// How many characters a query can match: all but the spaces, which queries leave out.
    let matchableCount: Int

    init(_ text: String) {
        let original = Array(text)
        characters = original.map(Self.fold)
        matchableCount = original.count { !$0.isWhitespace }
        var bonuses: [Int] = []
        bonuses.reserveCapacity(original.count)
        var previous = CharacterClass.whitespace
        for character in original {
            let current = CharacterClass(character)
            bonuses.append(Self.bonus(for: current, after: previous))
            previous = current
        }
        self.bonuses = bonuses
    }

    /// Lowercased and without accents, so `Á` matches `a`. A character that would fold into several, like
    /// `ß`, stays as it is.
    static func fold(_ character: Character) -> Character {
        if let ascii = character.asciiValue {
            return (65...90).contains(ascii) ? Character(UnicodeScalar(ascii + 32)) : character
        }
        let folded = String(character).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        return folded.count == 1 ? Character(folded) : character
    }

    private enum CharacterClass {
        case whitespace, slash, punctuation, lower, upper, number, letter

        init(_ character: Character) {
            if character.isWhitespace { self = .whitespace }
            else if character == "/" { self = .slash }
            else if character.isNumber { self = .number }
            else if character.isLowercase { self = .lower }
            else if character.isUppercase { self = .upper }
            else if character.isLetter { self = .letter }
            else { self = .punctuation }
        }

        var isWord: Bool {
            switch self {
            case .lower, .upper, .number, .letter: true
            case .whitespace, .slash, .punctuation: false
            }
        }
    }

    /// The first letter of the text or of a word scores most, then the first letter of a folder or after
    /// punctuation, then a capital or digit inside a word, as in `myNote2`.
    private static func bonus(for current: CharacterClass, after previous: CharacterClass) -> Int {
        guard current.isWord else { return 8 }
        switch previous {
        case .whitespace: return 10
        case .slash: return 9
        case .punctuation: return 8
        default:
            let startsPart = (previous == .lower && current == .upper) || (previous != .number && current == .number)
            return startsPart ? 7 : 0
        }
    }
}
