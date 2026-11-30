import Foundation

extension BaseFile {
    /// A key for a new formula called `name`, so that `formula.<key>` reads as one name in an expression:
    /// lowercase ASCII letters, digits and underscores, starting with a letter. Accents and other scripts
    /// are spelled in ASCII (`Preço médio` gives `preco_medio`), and a key the base already has gets a
    /// number (`valor_2`, `valor_3`).
    public func newFormulaKey(for name: String) -> String {
        let ascii = name.applyingTransform(StringTransform(rawValue: "Any-Latin; Latin-ASCII"), reverse: false) ?? name
        let words = ascii.lowercased().split(whereSeparator: { !($0.isASCII && ($0.isLetter || $0.isNumber)) })
        // After `formula.` the lexer reads a digit as the start of a number.
        let prefix = words.first?.first?.isNumber == true ? "f_" : ""
        var key = ""
        // Whole words, up to 32 characters, so a long name doesn't give a long key. A longer first word is cut.
        for word in words {
            let next = key.isEmpty ? String(word.prefix(32 - prefix.count)) : key + "_" + word
            guard prefix.count + next.count <= 32 else { break }
            key = next
        }
        key = key.isEmpty ? "formula" : prefix + key

        let taken = Set(formulas.keys.map { $0.lowercased() })
        var candidate = key
        var number = 2
        while taken.contains(candidate) {
            candidate = "\(key)_\(number)"
            number += 1
        }
        return candidate
    }

    /// The formulas that read `formula.<key>`, directly or through other formulas, by key, in the order of
    /// their column titles. One that doesn't parse is left out, since its column shows an error anyway.
    public func formulas(using key: String) -> [String] {
        let expressions = formulas.compactMapValues { try? BaseExpression.parse($0) }
        var users: Set<String> = []
        var unchecked = [key]
        while let used = unchecked.popLast() {
            for (name, expression) in expressions where name != key && !users.contains(name) && expression.uses(formula: used) {
                users.insert(name)
                unchecked.append(name)
            }
        }
        return users.sorted { title(for: "formula." + $0).localizedStandardCompare(title(for: "formula." + $1)) == .orderedAscending }
    }

    /// Whether the base's own filters read `formula.<key>`, directly or through other formulas, and the
    /// indexes of the views whose filters do.
    public func filters(using key: String) -> (base: Bool, views: [Int]) {
        let keys = [key] + formulas(using: key)
        func uses(_ filter: Filter?) -> Bool {
            filter?.expressions.contains { source in
                guard let expression = try? BaseExpression.parse(source) else { return false }
                return keys.contains { expression.uses(formula: $0) }
            } ?? false
        }
        return (uses(filters), views.indices.filter { uses(views[$0].filters) })
    }
}

private extension BaseFile.Filter {
    var expressions: [String] {
        switch self {
        case .expression(let source): [source]
        case .and(let filters), .or(let filters), .not(let filters): filters.flatMap(\.expressions)
        }
    }
}

extension BaseExpression {
    /// Whether it reads `formula.<key>` or `formula['<key>']`, which is how `RowEvaluation` looks up another formula.
    func uses(formula key: String) -> Bool {
        switch self {
        case .member(.identifier("formula"), let name), .index(.identifier("formula"), .literal(.string(let name))): name == key
        case .literal, .identifier: false
        case .list(let items): items.contains { $0.uses(formula: key) }
        case .object(let entries): entries.values.contains { $0.uses(formula: key) }
        case .member(let base, _): base.uses(formula: key)
        case .index(let base, let index): base.uses(formula: key) || index.uses(formula: key)
        case .call(let function, let arguments): function.uses(formula: key) || arguments.contains { $0.uses(formula: key) }
        case .unary(_, let operand): operand.uses(formula: key)
        case .binary(_, let left, let right): left.uses(formula: key) || right.uses(formula: key)
        }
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
        let source = BaseFormulaEdit.oneLine(expression)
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
    /// one that uses itself says so in its values. It runs the text as saving writes it, on one line, so a
    /// line break inside a string shows as the space it becomes.
    public func preview(_ expression: String, key: String, rows paths: [String]) -> FormulaPreview {
        let source = BaseFormulaEdit.oneLine(expression)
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

    /// The type most notes give the property `key`.
    public func inferredType(of key: String) -> PropertyType {
        PropertyType.inferred(forKey: key, from: records.compactMap { $0.properties[key] })
    }

    /// The properties of the notes the base's own filters let in, whichever view shows them, sorted by name.
    public func propertyKeys() -> [String] {
        var keys: Set<String> = []
        for record in records where base.filters.map({ RowEvaluation(query: self, record: record).passes($0) }) ?? true {
            keys.formUnion(record.properties.keys)
        }
        return keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }
}

/// A formula as the table's editor holds it: its key, the name its column shows and its expression, and
/// the name and expression the edit started from. Saving writes only the fields that differ from those, so
/// a change made to the file meanwhile, in Obsidian or by a sync, isn't written over.
public struct BaseFormulaEdit: Equatable, Sendable {
    /// `nil` for a new formula, which gets a key from its name when it's saved.
    public var key: String?
    public var name: String
    public var expression: String
    /// What the base had when the edit started, caught up by `rebase(on:)`. `nil` for an edit that didn't
    /// start from a base, which is written whole.
    public private(set) var startingName: String?
    public private(set) var startingExpression: String?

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
        startingName = name
        startingExpression = expression
    }

    public var nameChanged: Bool {
        guard let startingName else { return true }
        return name.trimmingCharacters(in: .whitespacesAndNewlines) != startingName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public var expressionChanged: Bool {
        guard let startingExpression else { return true }
        return Self.oneLine(expression) != Self.oneLine(startingExpression)
    }

    public var hasChanges: Bool { nameChanged || expressionChanged }

    /// A name and an expression that parses.
    public var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !expression.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && FormulaPreview.problem(in: expression) == nil
    }

    /// Catches up with the base read again: a field not changed in the editor takes the base's new value,
    /// and a changed one keeps the text typed. A formula the base no longer has stays as it was.
    public mutating func rebase(on base: BaseFile) {
        guard let key, base.formulas[key] != nil else { return }
        let current = BaseFormulaEdit(key, in: base)
        if !nameChanged { name = current.name }
        if !expressionChanged { expression = current.expression }
        startingName = current.name
        startingExpression = current.expression
    }

    /// The expression as the file gets it: trimmed, and on one line, since the writer puts every value
    /// on one line.
    static func oneLine(_ expression: String) -> String {
        String(expression.trimmingCharacters(in: .whitespacesAndNewlines).map { $0.isNewline ? " " : $0 })
    }
}

extension BaseFileWriter {
    /// Saves a formula edited in the table. A new one gets a key from its name that `original` doesn't
    /// have yet, so a formula added in Obsidian meanwhile stays, and its column goes at the end of view
    /// `index`. The name becomes the column's display name, unless it's empty or the key itself. An
    /// existing formula gets only the fields the edit changed. Gives back `original` when nothing changes.
    public static func saving(_ edit: BaseFormulaEdit, inView index: Int, of original: String) throws(BaseError) -> String {
        let expression = BaseFormulaEdit.oneLine(edit.expression)
        guard !expression.isEmpty else { throw .syntax("The formula is empty.") }
        if let problem = FormulaPreview.problem(in: expression) { throw .syntax(problem) }

        let name = edit.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = try BaseFile.parse(original)
        func displayName(forKey key: String) -> String? { name.isEmpty || name == key ? nil : name }

        guard let key = edit.key else {
            let key = base.newFormulaKey(for: name)
            var text = try settingFormula(key, to: expression, in: original)
            text = try addingColumn("formula." + key, toView: index, of: text)
            return try settingDisplayName(displayName(forKey: key), forColumn: "formula." + key, in: text)
        }
        guard base.formulas[key] != nil else {
            throw .invalidFile("The base no longer has the formula “\(key)”, so the edit wasn't saved.")
        }
        var text = original
        if edit.expressionChanged {
            text = try settingFormula(key, to: expression, in: text)
        }
        if edit.nameChanged {
            text = try settingDisplayName(displayName(forKey: key), forColumn: "formula." + key, in: text)
        }
        return text
    }
}
