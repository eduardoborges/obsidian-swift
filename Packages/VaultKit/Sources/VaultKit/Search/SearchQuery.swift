import Foundation

/// A search in Obsidian's syntax: `meeting -work`, `"exact phrase"`, `tag:#idea`, `line:(mix flour)`,
/// `[status:done]`, `/\d{4}/`. Every word has to match, `OR` takes either side, and a `-` in front leaves
/// out the files that match what follows it.
public indirect enum SearchQuery: Hashable, Sendable {
    case term(SearchTerm)
    /// Every query matches. An empty list matches every file.
    case and([SearchQuery])
    case or([SearchQuery])
    case not(SearchQuery)
    /// `tag:#idea`, without the `#`. Nested tags like `#idea/visual` match too.
    case tag(String)
    /// `line:(…)`, `block:(…)`, `section:(…)` and the task operators: the query matches inside a single
    /// line, block, section or task.
    case within(SearchUnit, SearchQuery)
    /// `[status]`, or `[status:done]` when the value has to match too.
    case property(String, value: SearchQuery?)
    /// `null` in a property's value: the property is there, but empty.
    case emptyValue
    /// `<5` or `>5` in a property's value.
    case compare(SearchComparison, String)
}

public struct SearchTerm: Hashable, Sendable {
    public enum Field: Hashable, Sendable {
        /// A plain word, found in a note's path or text, or in another file's name.
        case nameOrContent
        /// `content:`
        case content
        /// `file:`, the file's name with its extension.
        case fileName
        /// `path:`, from the vault's folder.
        case path
    }

    public enum Pattern: Hashable, Sendable {
        /// A word, or a phrase in quotes.
        case text(String)
        /// `/pattern/`. Obsidian runs JavaScript regular expressions. These run as ICU's, which read the
        /// same for everyday patterns.
        case regex(String)
    }

    public var pattern: Pattern
    public var field: Field
    /// Set by `match-case:`. Case is ignored otherwise.
    public var matchesCase: Bool

    public init(_ pattern: Pattern, field: Field = .nameOrContent, matchesCase: Bool = false) {
        self.pattern = pattern
        self.field = field
        self.matchesCase = matchesCase
    }
}

public enum SearchUnit: Hashable, Sendable {
    case line, block
    /// The text from one heading to the next.
    case section
    /// `task:`, any task.
    case task
    /// `task-todo:`, a task with an empty box.
    case openTask
    /// `task-done:`, a task with anything in its box, like `x`.
    case doneTask
}

public enum SearchComparison: Hashable, Sendable {
    case lessThan, greaterThan
}

extension SearchQuery {
    /// Reads `text` the way Obsidian reads a search as it is typed: nothing is an error. An unclosed quote,
    /// parenthesis or bracket runs to the end, and a word with a colon that isn't an operator is plain text.
    public init(parsing text: String) {
        var parser = SearchParser(text)
        self = parser.parseAll(in: .init())
    }

    /// Nothing to search for yet, as while an operator, a quote or a group is still being typed. Such a
    /// query matches every file.
    public var isEmpty: Bool {
        self == .and([])
    }

    /// Whether adding text to a file can only turn a miss into a match, never the other way around.
    /// The search skips a file's lines and blocks when such a query can't match the whole file.
    var isMonotone: Bool {
        switch self {
        case .term, .tag, .property, .emptyValue, .compare: true
        case .and(let queries), .or(let queries): queries.allSatisfy(\.isMonotone)
        case .not: false
        case .within(_, let query): query.isMonotone
        }
    }
}

private struct SearchParser {
    struct Context {
        enum Kind {
            case terms(SearchTerm.Field)
            /// After `tag:`, where words are tags.
            case tags
            /// Inside `[property:…]`, where `null`, `<5` and `>5` mean something.
            case propertyValue
        }

        var kind = Kind.terms(.nameOrContent)
        var matchesCase = false
    }

    private let characters: [Character]
    private var position = 0

    init(_ text: String) {
        characters = Array(text)
    }

    private var current: Character? {
        position < characters.count ? characters[position] : nil
    }

    private func character(at offset: Int) -> Character? {
        position + offset < characters.count ? characters[position + offset] : nil
    }

    mutating func parseAll(in context: Context) -> SearchQuery {
        var queries: [SearchQuery] = []
        while current != nil {
            let query = parseOr(in: context)
            if query != .and([]) {
                queries.append(query)
            }
            // A `)` with no group to close.
            if current == ")" { position += 1 }
        }
        return Self.combine(queries, with: SearchQuery.and)
    }

    /// Words side by side must all match, and `OR` binds less tightly: `a b OR c` is `(a b) OR c`.
    private mutating func parseOr(in context: Context) -> SearchQuery {
        var branches: [[SearchQuery]] = [[]]
        while true {
            skipWhitespace()
            guard current != nil, current != ")" else { break }
            if isAtOr {
                position += 2
                branches.append([])
            } else if let query = parseUnary(in: context), query != .and([]) {
                branches[branches.count - 1].append(query)
            }
        }
        // `a OR` while the next word is still being typed shouldn't match every file.
        let terms = branches.filter { !$0.isEmpty }.map { Self.combine($0, with: SearchQuery.and) }
        return Self.combine(terms, with: SearchQuery.or)
    }

    /// No queries make `.and([])`, which matches every file.
    private static func combine(_ queries: [SearchQuery], with group: ([SearchQuery]) -> SearchQuery) -> SearchQuery {
        switch queries.count {
        case 0: .and([])
        case 1: queries[0]
        default: group(queries)
        }
    }

    private var isAtOr: Bool {
        guard current == "O", character(at: 1) == "R" else { return false }
        guard let next = character(at: 2) else { return true }
        return next.isWhitespace || next == "("
    }

    private mutating func parseUnary(in context: Context) -> SearchQuery? {
        if current == "-" {
            position += 1
            // A lone `-`, or one before an operator with nothing after it yet, excludes nothing.
            guard let next = current, !next.isWhitespace, next != ")",
                  let operand = parsePrimary(in: context), operand != .and([]) else { return nil }
            return .not(operand)
        }
        return parsePrimary(in: context)
    }

    private mutating func parsePrimary(in context: Context) -> SearchQuery? {
        switch current {
        case nil:
            return nil
        case "(":
            position += 1
            let query = parseOr(in: context)
            if current == ")" { position += 1 }
            return query == .and([]) ? nil : query
        case "\"":
            let phrase = readPhrase()
            return phrase.isEmpty ? nil : term(.text(phrase), isWord: false, in: context)
        case "[" where !context.isPropertyValue:
            return readProperty(in: context)
        case "/":
            if let pattern = readRegex() {
                return term(.regex(pattern), isWord: false, in: context)
            }
        default:
            if !context.isPropertyValue, let query = readOperator(in: context) {
                return query
            }
        }
        return term(.text(readWord()), isWord: true, in: context)
    }

    private func term(_ pattern: SearchTerm.Pattern, isWord: Bool, in context: Context) -> SearchQuery {
        switch context.kind {
        case .terms(let field):
            return .term(SearchTerm(pattern, field: field, matchesCase: context.matchesCase))
        case .tags:
            switch pattern {
            case .text(let text), .regex(let text):
                let tag = text.hasPrefix("#") ? String(text.dropFirst()) : text
                // `tag:#` before the tag's name is typed.
                return tag.isEmpty ? .and([]) : .tag(tag)
            }
        case .propertyValue:
            if isWord, case .text(let word) = pattern {
                if word == "null" { return .emptyValue }
                if word.count > 1, let first = word.first, first == "<" || first == ">" {
                    return .compare(first == "<" ? .lessThan : .greaterThan, String(word.dropFirst()))
                }
            }
            return .term(SearchTerm(pattern, matchesCase: context.matchesCase))
        }
    }

    /// `file:…`, `line:(…)` and the rest. Returns `nil`, and reads nothing, when the text here isn't one.
    private mutating func readOperator(in context: Context) -> SearchQuery? {
        var end = position
        while end < characters.count, characters[end].isLetter || characters[end] == "-" {
            end += 1
        }
        guard end < characters.count, characters[end] == ":",
              let searchOperator = Operator(String(characters[position..<end])) else { return nil }
        position = end + 1

        var operandContext = context
        var unit: SearchUnit?
        switch searchOperator {
        case .field(let field):
            operandContext.kind = .terms(field)
        case .matchCase(let matchesCase):
            operandContext.matchesCase = matchesCase
        case .tag:
            operandContext.kind = .tags
        case .unit(let searchUnit):
            operandContext.kind = .terms(.nameOrContent)
            unit = searchUnit
        }
        let operand: SearchQuery
        if let next = current, !next.isWhitespace, next != ")" {
            operand = parsePrimary(in: operandContext) ?? .and([])
        } else {
            operand = .and([])
        }
        guard let unit else { return operand }
        // `task-todo:` on its own lists every open task. `line:(` alone leaves the search as it was, like `file:`.
        let isTask = unit == .task || unit == .openTask || unit == .doneTask
        return isTask || operand != .and([]) ? .within(unit, operand) : .and([])
    }

    /// From an opening quote to the closing one. `\"` is a quote inside the phrase.
    private mutating func readPhrase() -> String {
        position += 1
        var phrase = ""
        while let character = current {
            position += 1
            if character == "\"" { break }
            if character == "\\", let next = current, next == "\"" || next == "\\" {
                phrase.append(next)
                position += 1
            } else {
                phrase.append(character)
            }
        }
        return phrase
    }

    /// `/pattern/`, ending at a slash followed by a space, a parenthesis, a bracket or the end. Returns
    /// `nil`, and reads nothing, when there's no such slash: `/usr` is a word.
    private mutating func readRegex() -> String? {
        var end = position + 1
        while end < characters.count {
            switch characters[end] {
            case "\\":
                end += 2
                continue
            case "/":
                let next = end + 1 < characters.count ? characters[end + 1] : nil
                if end > position + 1, next.map({ $0.isWhitespace || $0 == ")" || $0 == "]" }) ?? true {
                    let pattern = String(characters[(position + 1)..<end])
                    position = end + 1
                    return pattern
                }
            default:
                break
            }
            end += 1
        }
        return nil
    }

    private mutating func readWord() -> String {
        let start = position
        while let character = current, !character.isWhitespace, character != "(", character != ")" {
            position += 1
        }
        if position == start {
            // A `(` or `)` can't start a word, but each character has to be read once.
            position += 1
        }
        return String(characters[start..<position])
    }

    /// `[key]` or `[key:value]`. The value is a query of its own: `[status:draft OR done]`.
    private mutating func readProperty(in context: Context) -> SearchQuery? {
        position += 1
        var inner: [Character] = []
        var nesting = 0
        var inQuote = false
        while let character = current {
            position += 1
            if character == "\"" {
                inQuote.toggle()
            } else if !inQuote, character == "[" {
                nesting += 1
            } else if !inQuote, character == "]" {
                if nesting == 0 { break }
                nesting -= 1
            }
            inner.append(character)
        }

        let colon = Self.firstColon(in: inner)
        var key = String(colon.map { inner[..<$0] } ?? inner[...]).trimmingCharacters(in: .whitespaces)
        if key.count > 1, key.hasPrefix("\""), key.hasSuffix("\"") {
            key = String(key.dropFirst().dropLast())
        }
        guard !key.isEmpty else { return nil }

        guard let colon else { return .property(key, value: nil) }
        var valueParser = SearchParser(String(inner[(colon + 1)...]))
        let value = valueParser.parseAll(in: Context(kind: .propertyValue, matchesCase: context.matchesCase))
        return .property(key, value: value == .and([]) ? nil : value)
    }

    private static func firstColon(in characters: [Character]) -> Int? {
        var inQuote = false
        for (index, character) in characters.enumerated() {
            if character == "\"" { inQuote.toggle() }
            if character == ":", !inQuote { return index }
        }
        return nil
    }

    private mutating func skipWhitespace() {
        while let character = current, character.isWhitespace {
            position += 1
        }
    }
}

/// What an operator does to the words after it.
private enum Operator {
    case field(SearchTerm.Field)
    case matchCase(Bool)
    case tag
    case unit(SearchUnit)

    init?(_ name: String) {
        switch name {
        case "file": self = .field(.fileName)
        case "path": self = .field(.path)
        case "content": self = .field(.content)
        case "match-case": self = .matchCase(true)
        case "ignore-case": self = .matchCase(false)
        case "tag": self = .tag
        case "line": self = .unit(.line)
        case "block": self = .unit(.block)
        case "section": self = .unit(.section)
        case "task": self = .unit(.task)
        case "task-todo": self = .unit(.openTask)
        case "task-done": self = .unit(.doneTask)
        default: return nil
        }
    }
}

private extension SearchParser.Context {
    var isPropertyValue: Bool {
        if case .propertyValue = kind { true } else { false }
    }
}
