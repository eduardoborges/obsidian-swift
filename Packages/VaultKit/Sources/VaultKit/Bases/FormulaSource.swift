import Foundation

extension BaseFile {
    /// The note property `formula.<key>` is worked out from, when it reads exactly one, directly or through other
    /// formulas: `valor` for `"R$ " + valor.toFixed(2)`. Editing the formula's cell edits that property. `nil` when
    /// the formula reads none, more than one, the whole `note` or a formula it names at run time, or doesn't parse.
    public func sourceProperty(ofFormula key: String) -> String? {
        var visited: Set<String> = []
        guard let properties = properties(readBy: key, visited: &visited), properties.count == 1 else { return nil }
        return properties.first
    }

    /// The note properties a formula reads, with the ones of the formulas it reads. `nil` when that can't be told.
    private func properties(readBy key: String, visited: inout Set<String>) -> Set<String>? {
        // A formula that reads itself shows an error, so the second visit adds nothing.
        guard visited.insert(key).inserted else { return [] }
        guard let source = formulas[key], let expression = try? BaseExpression.parse(source) else { return nil }
        var reads = BaseExpression.Reads()
        expression.collectReads(into: &reads, locals: [])
        guard !reads.isOpenEnded else { return nil }
        var properties = reads.properties
        for formula in reads.formulas {
            guard let more = self.properties(readBy: formula, visited: &visited) else { return nil }
            properties.formUnion(more)
        }
        return properties
    }
}

extension BaseExpression {
    /// What an expression reads from the row it's worked out for, following `RowEvaluation`'s rules for names.
    struct Reads {
        var properties: Set<String> = []
        var formulas: Set<String> = []
        /// Reads the whole `note`, or a property or formula whose name is worked out, so its properties can't be told.
        var isOpenEnded = false
    }

    func collectReads(into reads: inout Reads, locals: Set<String>) {
        func collect(_ expressions: [BaseExpression], locals: Set<String> = locals) {
            for expression in expressions {
                expression.collectReads(into: &reads, locals: locals)
            }
        }
        switch self {
        case .literal:
            break
        case .identifier(let name):
            guard !locals.contains(name) else { break }
            switch name {
            case "note": reads.isOpenEnded = true
            // The file's own fields and `this`, which is another file.
            case "file", "this": break
            default: reads.properties.insert(name)
            }
        case .member(.identifier("formula"), let name) where !locals.contains("formula"):
            reads.formulas.insert(name)
        case .index(.identifier("formula"), .literal(.string(let name))) where !locals.contains("formula"):
            reads.formulas.insert(name)
        case .member(.identifier("note"), let name) where !locals.contains("note"):
            reads.properties.insert(name)
        case .index(.identifier("note"), .literal(.string(let name))) where !locals.contains("note"):
            reads.properties.insert(name)
        case .index(.identifier("formula"), _) where !locals.contains("formula"),
             .index(.identifier("note"), _) where !locals.contains("note"):
            reads.isOpenEnded = true
        // `this.<name>` reads the file the base shows in, not the row.
        case .member(.identifier("this"), _) where !locals.contains("this"),
             .member(.member(.identifier("this"), "formula"), _) where !locals.contains("this"):
            break
        case .member(let base, _):
            base.collectReads(into: &reads, locals: locals)
        case .index(let base, let index):
            collect([base, index])
        case .list(let items):
            collect(items)
        case .object(let entries):
            collect(Array(entries.values))
        case .call(.identifier, let arguments):
            collect(arguments)
        case .call(.member(let receiver, let method), let arguments):
            receiver.collectReads(into: &reads, locals: locals)
            // As in `RowEvaluation.listCallback`: the first argument of these sees each item as `value` and its
            // place as `index`, and `reduce`'s also sees `acc`. The rest see the names outside.
            switch method {
            case "map", "filter", "reduce":
                let scope = locals.union(method == "reduce" ? ["value", "index", "acc"] : ["value", "index"])
                collect(Array(arguments.prefix(1)), locals: scope)
                collect(Array(arguments.dropFirst()))
            default:
                collect(arguments)
            }
        case .call(let function, let arguments):
            collect([function] + arguments)
        case .unary(_, let operand):
            operand.collectReads(into: &reads, locals: locals)
        case .binary(_, let left, let right):
            collect([left, right])
        }
    }
}
