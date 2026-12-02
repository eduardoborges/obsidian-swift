import Foundation

/// A menu bar command the command palette lists.
public struct PaletteCommand: Equatable, Sendable {
    /// Its place in the menu bar, as `Format › Bold`.
    public let title: String
    /// Whether it can run for the view that had the keyboard when the palette opened.
    public let isEnabled: Bool

    public init(title: String, isEnabled: Bool) {
        self.title = title
        self.isEnabled = isEnabled
    }
}

/// A command the palette shows for what's typed.
public struct CommandMatch: Equatable, Sendable {
    /// Where the command is in the list the palette ranked.
    public let index: Int
    /// The characters of its title that matched, as offsets in `Character`s.
    public let highlights: [Int]
}

/// Ranks the menu bar's commands for the command palette, as Quick Open ranks files.
public enum CommandSearch {
    /// The commands whose title holds the query's letters in order, best match first. A command used lately wins over
    /// another that matches as well. An empty query lists the commands used lately, newest first, then the rest in
    /// menu order. Either way the ones that can't run now come last.
    ///
    /// `recent` holds the titles of the commands run lately, newest first.
    public static func rank(_ commands: [PaletteCommand], for query: String, recent: [String]) -> [CommandMatch] {
        let recency = Dictionary(recent.enumerated().map { ($1, $0) }) { first, _ in first }
        let pattern = FuzzyPattern(query)
        var found: [(match: CommandMatch, score: Int, recency: Int, isEnabled: Bool)] = []
        for (index, command) in commands.enumerated() {
            var score = 0
            var highlights: [Int] = []
            if !pattern.characters.isEmpty {
                guard let match = FuzzyMatch(pattern, in: FuzzyText(command.title)) else { continue }
                score = match.score
                highlights = match.positions
            }
            let match = CommandMatch(index: index, highlights: highlights)
            found.append((match, score, recency[command.title] ?? .max, command.isEnabled))
        }
        return found.sorted { a, b in
            if a.isEnabled != b.isEnabled { return a.isEnabled }
            if a.score != b.score { return a.score > b.score }
            if a.recency != b.recency { return a.recency < b.recency }
            return a.match.index < b.match.index
        }.map(\.match)
    }
}

/// The titles of the commands run lately from the palette, newest first.
public struct RecentCommands: Equatable, Sendable {
    public static let limit = 20

    public private(set) var titles: [String]

    public init(titles: [String] = []) {
        self.titles = Array(titles.prefix(Self.limit))
    }

    /// Puts `title` first, and drops the oldest past `limit`.
    public mutating func add(_ title: String) {
        titles.removeAll { $0 == title }
        titles.insert(title, at: 0)
        titles = Array(titles.prefix(Self.limit))
    }
}
