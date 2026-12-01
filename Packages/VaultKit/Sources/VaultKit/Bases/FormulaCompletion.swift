import Foundation

/// A suggestion for the name being typed at the end of a formula.
public struct FormulaCompletion: Equatable, Sendable, Identifiable {
    public enum Kind: Sendable {
        case property, formula, fileField, function, method, field
    }

    /// What the list shows, like `autor`, `formula.restantes` or `round(digits)`.
    public let label: String
    public let detail: String
    /// The formula's whole text with the suggestion in place of the name being typed.
    public let text: String
    public let kind: Kind
    public var id: String { text }

    public static let limit = 8

    /// Up to `limit` suggestions for the name at the end of `text`, the caret being there. After
    /// `formula.` they're the formulas, after `file.` the file's fields and methods, after `this.` its
    /// file, after another value's dot its methods, and otherwise properties, formulas, functions, file
    /// fields and `this.file`. When the text shows the value's type, as `"texto".` and `duration("1d").` do,
    /// the list holds only that type's members, its own before the ones every value has. A name matches by
    /// its start, ignoring case and accents, and a formula also matches by its key alone and by the name its
    /// column shows, from `formulaNames` by key. Nothing is suggested inside a string or a regular expression.
    public static func suggestions(
        for text: String, properties: [String], formulas: [String], formulaNames: [String: String] = [:],
        catalog: FormulaCatalog = .standard
    ) -> [FormulaCompletion] {
        guard !endsInsideLiteral(text) else { return [] }
        let name = String(text.reversed().prefix(while: isNameCharacter).reversed())
        // A name can't start with a digit, so this is part of a number.
        if name.first?.isNumber == true { return [] }
        let start = text.dropLast(name.count)

        var candidates: [Candidate] = []
        if start.last == "." {
            let value = start.dropLast()
            guard let receiver = receiver(before: value) else { return [] }
            switch receiver {
            case "formula":
                candidates = formulas.filter(isMemberName).map { key in
                    Candidate(key, formulaNames[key] ?? "Formula", key, .formula, matching: [key] + [formulaNames[key]].compactMap { $0 })
                }
            case "file", "this.file":
                candidates = members(of: .file, in: catalog)
            case "note":
                candidates = properties.filter(isMemberName).map { Candidate($0, "Property", $0, .property) }
            case "this":
                // `this` holds only the base's own file.
                candidates = [Candidate("file", thisFile, "file", .fileField)]
            case let number where number.first?.isNumber == true:
                // `2.` is more likely the start of `2.5` than a method call.
                guard !name.isEmpty else { return [] }
                candidates = members(of: .number, in: catalog)
            default:
                candidates = members(of: type(ending: value, in: catalog), in: catalog)
            }
        } else {
            guard !name.isEmpty else { return [] }
            candidates = properties.map { key in
                Candidate(key, "Property", isBareName(key) ? key : #"note[""# + escaped(key) + #""]"#, .property)
            }
            candidates += formulas.filter(isMemberName).map { key in
                Candidate("formula." + key, formulaNames[key] ?? "Formula", "formula." + key, .formula,
                          matching: ["formula." + key, key] + [formulaNames[key]].compactMap { $0 })
            }
            // Functions go before the file fields: every field matches what's typed for `file`, and there
            // are more of them than the list shows, so they would push out `file(path)`.
            candidates += catalog.functions.map { Candidate(entry: $0, .function) }
            candidates += catalog.fileFields.map { field in
                Candidate("file." + field.name, field.summary, "file." + field.name, .fileField)
            }
            candidates.append(Candidate("this.file", thisFile, "this.file", .fileField))
        }

        let typed = folded(name)
        var seen: Set<String> = []
        var completions: [FormulaCompletion] = []
        for candidate in candidates where candidate.insertion != name && candidate.matching.contains(where: { folded($0).hasPrefix(typed) }) {
            let completion = FormulaCompletion(label: candidate.label, detail: candidate.detail, text: String(start) + candidate.insertion, kind: candidate.kind)
            guard seen.insert(completion.text).inserted else { continue }
            completions.append(completion)
            if completions.count == limit { break }
        }
        return completions
    }

    private static let thisFile = "The base's own file"

    /// The fields and methods of a value of `type`: its own first, then the ones every value has. Without a
    /// type, all of them in the catalog's order.
    private static func members(of type: FormulaCatalog.Entry.Receiver?, in catalog: FormulaCatalog) -> [Candidate] {
        let member = { (entry: FormulaCatalog.Entry) in Candidate(entry: entry, entry.isField ? .field : .method) }
        guard let type else { return catalog.members.map(member) }
        let fields = type == .file ? catalog.fileFields.map { Candidate(entry: $0, .fileField) } : []
        return fields + (catalog.members.filter { $0.receivers.contains(type) }
            + catalog.members.filter { $0.receivers.contains(.any) }).map(member)
    }

    /// The type of the value at the end of `text`, when the text alone says it: a string or regular
    /// expression literal, or a call to a function that always gives one type, like `duration("1d")`.
    static func type(ending text: Substring, in catalog: FormulaCatalog) -> FormulaCatalog.Entry.Receiver? {
        switch text.last {
        case "\"", "'": return .string
        case "/": return .regex
        case ")":
            guard let function = BaseExpression.trailingFunction(in: String(text)) else { return nil }
            return catalog.functions.first { $0.name == function }?.returns
        default: return nil
        }
    }

    private struct Candidate {
        let label: String
        let detail: String
        let insertion: String
        let kind: Kind
        /// The names that pick it when they start with what's typed.
        let matching: [String]

        init(_ label: String, _ detail: String, _ insertion: String, _ kind: Kind, matching: [String]? = nil) {
            self.label = label
            self.detail = detail
            self.insertion = insertion
            self.kind = kind
            self.matching = matching ?? [label]
        }

        init(entry: FormulaCatalog.Entry, _ kind: Kind) {
            self.init(entry.signature, entry.summary, entry.insertion, kind, matching: [entry.name])
        }
    }

    // MARK: Reading the text

    /// The characters a name is made of, as the lexer reads them.
    static func isNameCharacter(_ character: Character) -> Bool {
        character.isLetter || character.isNumber || character == "_" || character == "$"
    }

    /// A name that can follow a dot, like the key in `formula.restantes`.
    static func isMemberName(_ key: String) -> Bool {
        guard let first = key.first, first.isLetter || first == "_" || first == "$" else { return false }
        return key.allSatisfy(isNameCharacter)
    }

    /// A property name that reads as that property on its own. `true` reads as a value and `file` as the
    /// row's file, so those, like `due-date`, are written as `note["due-date"]`.
    static func isBareName(_ key: String) -> Bool {
        isMemberName(key) && !["true", "false", "null", "file", "note", "this", "formula"].contains(key)
    }

    /// What the dot at the end of `text` follows: `formula`, `this.file` or `nota`. Empty for a value that
    /// isn't a name, like `"texto"` or `(a + b)`, and `nil` when nothing a dot could follow is there.
    static func receiver(before text: Substring) -> String? {
        let chain = String(text.reversed().prefix { isNameCharacter($0) || $0 == "." }.reversed())
        if !chain.isEmpty { return chain }
        return text.last.map { ")]\"'/".contains($0) } == true ? "" : nil
    }

    /// Whether `text` stops inside a string or a regular expression. Read the way the lexer reads it: a
    /// backslash escapes the next character, and `/` opens a regular expression where a value can start.
    static func endsInsideLiteral(_ text: String) -> Bool {
        var rest = Substring(text)
        var expectsValue = true
        while let character = rest.popFirst() {
            if character.isWhitespace { continue }
            if character == "\"" || character == "'" {
                guard skipLiteral(&rest, closing: character, inClasses: false) else { return true }
                expectsValue = false
            } else if character == "/", expectsValue {
                guard skipLiteral(&rest, closing: "/", inClasses: true) else { return true }
                rest = rest.drop(while: \.isLetter)
                expectsValue = false
            } else if isNameCharacter(character) {
                rest = rest.drop(while: isNameCharacter)
                expectsValue = false
            } else {
                expectsValue = character != ")" && character != "]"
            }
        }
        return false
    }

    /// Moves past the closing character, or to the end when there's none. A closing `/` inside `[...]`
    /// doesn't count in a regular expression.
    private static func skipLiteral(_ rest: inout Substring, closing: Character, inClasses: Bool) -> Bool {
        var inClass = false
        while let character = rest.popFirst() {
            if character == "\\" {
                guard rest.popFirst() != nil else { return false }
            } else if character == closing, !inClass {
                return true
            } else if inClasses, character == "[" {
                inClass = true
            } else if inClasses, character == "]" {
                inClass = false
            }
        }
        return false
    }

    private static func folded(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    private static func escaped(_ key: String) -> String {
        key.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    }
}
