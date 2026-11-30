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
