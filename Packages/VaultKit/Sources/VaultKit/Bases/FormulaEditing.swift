import Foundation

extension BaseFile {
    /// A key for a new formula called `name`, so that `formula.<key>` reads as one name in an expression:
    /// lowercase ASCII letters, digits and underscores, starting with a letter. Accents and other scripts
    /// are spelled in ASCII (`Preço médio` gives `preco_medio`), and a key the base already has gets a
    /// number (`valor_2`, `valor_3`).
    public func newFormulaKey(for name: String) -> String {
        let ascii = name.applyingTransform(StringTransform(rawValue: "Any-Latin; Latin-ASCII"), reverse: false) ?? name
        var key = ""
        // Whole words, up to 32 characters, so a long name doesn't give a long key.
        for word in ascii.lowercased().split(whereSeparator: { !($0.isASCII && ($0.isLetter || $0.isNumber)) }) {
            let next = key.isEmpty ? String(word) : key + "_" + word
            guard next.count <= 32 else { break }
            key = next
        }
        if key.isEmpty {
            key = "formula"
        } else if key.first?.isLetter == false {
            // After `formula.` the lexer reads a digit as the start of a number.
            key = "f_" + key
        }

        let taken = Set(formulas.keys.map { $0.lowercased() })
        var candidate = key
        var number = 2
        while taken.contains(candidate) {
            candidate = "\(key)_\(number)"
            number += 1
        }
        return candidate
    }
}

/// What a formula being typed gives, before it's saved.
public struct FormulaPreview: Equatable, Sendable {
    /// Why the expression doesn't parse.
    public let problem: String?
    /// One value per row asked for, in the same order. Empty when the expression is empty or doesn't parse.
    public let values: [BaseValue]

    /// Why `expression` doesn't parse, or `nil` when it does or is empty. The parser's messages end by
    /// quoting the formula, which the editor shows right above, so that part is left out.
    public static func problem(in expression: String) -> String? {
        let source = expression.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !source.isEmpty else { return nil }
        do {
            _ = try BaseExpression.parse(source)
            return nil
        } catch {
            let quote = " in " + source
            return error.message.hasSuffix(quote) ? String(error.message.dropLast(quote.count)) : error.message
        }
    }
}

extension BaseQuery {
    /// Runs `expression` as the formula `key` over the rows at `paths`, with the base's other formulas, so
    /// one that uses itself says so in its values.
    public func preview(_ expression: String, key: String, rows paths: [String]) -> FormulaPreview {
        let source = expression.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !source.isEmpty else { return FormulaPreview(problem: nil, values: []) }
        if let problem = FormulaPreview.problem(in: source) {
            return FormulaPreview(problem: problem, values: [])
        }
        var draft = base
        draft.formulas[key] = source
        let query = with(draft)
        let values = paths.map { path in
            query.recordsByPath[path].map { RowEvaluation(query: query, record: $0).column("formula." + key) } ?? .null
        }
        return FormulaPreview(problem: nil, values: values)
    }

    /// The properties the notes at `paths` have, sorted by name.
    public func propertyKeys(of paths: [String]) -> [String] {
        var keys: Set<String> = []
        for path in paths {
            if let properties = recordsByPath[path]?.properties { keys.formUnion(properties.keys) }
        }
        return keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }
}

/// A formula as the table's editor holds it: its key, the name its column shows and its expression.
public struct BaseFormulaEdit: Equatable, Sendable {
    /// `nil` for a new formula, which gets a key from its name when it's saved.
    public var key: String?
    public var name: String
    public var expression: String

    public init(key: String?, name: String, expression: String) {
        self.key = key
        self.name = name
        self.expression = expression
    }

    /// The formula `key` as `base` has it, or a blank new one for `nil`.
    public init(_ key: String?, in base: BaseFile) {
        self.key = key
        name = key.map { base.title(for: "formula." + $0) } ?? ""
        expression = key.flatMap { base.formulas[$0] } ?? ""
    }

    /// A name and an expression that parses.
    public var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !expression.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && FormulaPreview.problem(in: expression) == nil
    }
}

extension BaseFileWriter {
    /// Saves a formula edited in the table. A new one gets a key from its name that `original` doesn't
    /// have yet, so a formula added in Obsidian meanwhile stays, and its column goes at the end of view
    /// `index`. The name becomes the column's display name, unless it's empty or the key itself. Gives back
    /// `original` when nothing changes.
    public static func saving(_ edit: BaseFormulaEdit, inView index: Int, of original: String) throws(BaseError) -> String {
        let expression = edit.expression.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !expression.isEmpty else { throw .syntax("The formula is empty.") }
        if let problem = FormulaPreview.problem(in: expression) { throw .syntax(problem) }

        let name = edit.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let key: String
        if let existing = edit.key {
            key = existing
        } else {
            key = try BaseFile.parse(original).newFormulaKey(for: name)
        }
        let column = "formula." + key
        var text = try settingFormula(key, to: expression, in: original)
        if edit.key == nil {
            text = try addingColumn(column, toView: index, of: text)
        }
        return try settingDisplayName(name.isEmpty || name == key ? nil : name, forColumn: column, in: text)
    }
}
