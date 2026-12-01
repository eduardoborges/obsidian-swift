import Foundation

/// Evaluates filters, formulas and columns for one row. A failure becomes a `.error` value that flows
/// through the rest of the formula, so one bad cell doesn't take down the table.
final class RowEvaluation {
    private let query: BaseQuery
    let record: BaseRecord?
    /// The row's file. `this` has one even when the index has no record for it.
    private let path: String?
    private var formulas: [String: BaseValue] = [:]
    /// Formulas can use other formulas; this catches a formula that ends up using itself.
    private var formulasInProgress: Set<String> = []
    private var thisEvaluation: RowEvaluation?

    init(query: BaseQuery, record: BaseRecord?, path: String? = nil) {
        self.query = query
        self.record = record
        self.path = path ?? record?.item.path
    }

    /// The row of the file `this` stands for, which reads what follows `this.`. Made once per row, so a formula
    /// that reads itself through `this.formula` stops.
    private var thisRow: RowEvaluation {
        if path == query.thisPath { return self }
        if let thisEvaluation { return thisEvaluation }
        let row = RowEvaluation(query: query, record: query.recordsByPath[query.thisPath], path: query.thisPath)
        thisEvaluation = row
        return row
    }

    func passes(_ filter: BaseFile.Filter) -> Bool {
        switch filter {
        case .expression(let source):
            let value = evaluate(source)
            if case .error(let message) = value {
                query.reportFilterProblem("Filter \(source): \(message)")
            }
            return value.isTruthy
        case .and(let filters): return filters.allSatisfy(passes)
        case .or(let filters): return filters.contains(where: passes)
        case .not(let filters): return !filters.contains(where: passes)
        }
    }

    /// A column key names a file field, a formula or a property. It isn't parsed as a formula, since a
    /// property like `due-date` would read as `due - date`.
    func column(_ key: String) -> BaseValue {
        if key.hasPrefix("file.") {
            return record.map { fileField(String(key.dropFirst(5)), path: $0.item.path) } ?? .null
        }
        if key.hasPrefix("formula.") {
            return formula(String(key.dropFirst(8)))
        }
        return record?.properties[key] ?? .null
    }

    func evaluate(_ source: String, locals: [String: BaseValue] = [:]) -> BaseValue {
        switch query.expression(source) {
        case .success(let expression): evaluate(expression, locals: locals)
        case .failure(let error): .error(error.message)
        }
    }

    private func formula(_ name: String) -> BaseValue {
        if let value = formulas[name] { return value }
        guard let source = query.base.formulas[name] else { return .error("Unknown formula \(name)") }
        guard formulasInProgress.insert(name).inserted else { return .error("Formula \(name) uses itself") }
        let value = evaluate(source)
        formulasInProgress.remove(name)
        formulas[name] = value
        return value
    }

    // MARK: Expressions

    private func evaluate(_ expression: BaseExpression, locals: [String: BaseValue]) -> BaseValue {
        switch expression {
        case .literal(let value):
            return value
        case .list(let items):
            // In Obsidian a failed item fails the whole formula, so a total over the list can't skip it.
            let values = items.map { evaluate($0, locals: locals) }
            return values.first(where: \.isError) ?? .list(values)
        case .object(let entries):
            return .object(entries.mapValues { evaluate($0, locals: locals) })
        case .identifier(let name):
            return identifier(name, locals: locals)
        case .member(.identifier("formula"), let name) where locals["formula"] == nil:
            return formula(name)
        // `this` is a file, but what follows its dot reads the row of that file, as in Obsidian: its properties,
        // `this.note`, `this.file` and `this.formula`. Methods are the file's.
        case .member(.member(.identifier("this"), "formula"), let name) where locals["this"] == nil:
            return thisRow.formula(name)
        case .member(.identifier("this"), let name) where locals["this"] == nil:
            return thisRow.member(ofThis: name)
        case .member(let base, let name):
            return member(name, of: evaluate(base, locals: locals))
        // `formula['Type icon']` names a formula whose key a dot can't reach.
        case .index(.identifier("formula"), let index) where locals["formula"] == nil:
            switch evaluate(index, locals: locals) {
            case .error(let message): return .error(message)
            case let name: return formula(name.text)
            }
        case .index(.member(.identifier("this"), "formula"), let index) where locals["this"] == nil:
            switch evaluate(index, locals: locals) {
            case .error(let message): return .error(message)
            case let name: return thisRow.formula(name.text)
            }
        case .index(.identifier("this"), let index) where locals["this"] == nil:
            switch evaluate(index, locals: locals) {
            case .error(let message): return .error(message)
            case let name: return thisRow.member(ofThis: name.text)
            }
        case .index(let base, let index):
            switch (evaluate(base, locals: locals), evaluate(index, locals: locals)) {
            case (.list(let list), .number):
                guard let position = Self.integer(evaluate(index, locals: locals)) else { return .null }
                return list.indices.contains(position) ? list[position] : .null
            case (.object(let object), .string(let key)):
                return object[key] ?? .null
            case (.file(let path), .string(let field)):
                return fileField(field, path: path)
            case (.error(let message), _), (_, .error(let message)):
                return .error(message)
            default:
                return .null
            }
        case .call(.identifier(let name), let arguments):
            return function(name, arguments, locals: locals)
        case .call(.member(let receiver, let name), let arguments):
            return method(name, of: evaluate(receiver, locals: locals), arguments, locals: locals)
        case .call:
            return .error("Only functions and methods can be called")
        case .unary("!", let operand):
            let value = evaluate(operand, locals: locals)
            if case .error = value { return value }
            return .bool(!value.isTruthy)
        case .unary(_, let operand):
            return arithmetic("-", .number(0), evaluate(operand, locals: locals))
        case .binary("&&", let left, let right):
            let value = evaluate(left, locals: locals)
            return value.isTruthy ? evaluate(right, locals: locals) : value
        case .binary("||", let left, let right):
            let value = evaluate(left, locals: locals)
            return value.isTruthy ? value : evaluate(right, locals: locals)
        case .binary(let operation, let left, let right):
            return binary(operation, evaluate(left, locals: locals), evaluate(right, locals: locals))
        }
    }

    private func identifier(_ name: String, locals: [String: BaseValue]) -> BaseValue {
        if let value = locals[name] { return value }
        switch name {
        case "file": return path.map(BaseValue.file) ?? .null
        case "note": return .object(record?.properties ?? [:])
        case "this": return .file(query.thisPath)
        default: return record?.properties[name] ?? .null
        }
    }

    /// `this.<name>`, read in this row: a name on its own, except that `formula` holds every formula.
    private func member(ofThis name: String) -> BaseValue {
        guard name == "formula" else { return identifier(name, locals: [:]) }
        return .object(Dictionary(uniqueKeysWithValues: query.base.formulas.keys.map { ($0, formula($0)) }))
    }

    private func member(_ name: String, of value: BaseValue) -> BaseValue {
        switch value {
        case .error: return value
        case .file(let path): return fileField(name, path: path)
        case .object(let object): return object[name] ?? .null
        case .string(let string) where name == "length", .url(let string, _) where name == "length":
            return .number(Double(string.count))
        case .list(let list) where name == "length": return .number(Double(list.count))
        case .date(let date):
            guard let milliseconds = MomentFormat.wholeMilliseconds(of: date) else { return .error(BaseDates.outOfRange) }
            if name == "timestamp" { return .number(Double(milliseconds)) }
            let parts = BaseDates.calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
            let field: Int? = switch name {
            case "year": parts.year
            case "month": parts.month
            case "day": parts.day
            case "hour": parts.hour
            case "minute": parts.minute
            case "second": parts.second
            // From the time stamp, since `nanosecond` reads .123 as .122999.
            case "millisecond": Int((milliseconds % 1_000 + 1_000) % 1_000)
            default: nil
            }
            return field.map { .number(Double($0)) } ?? .null
        case .duration(let duration):
            // Each field is the whole duration in that unit, so `(date(due) - today()).days` counts every day
            // until `due`. Obsidian measures it from now to now plus the duration, so a month is as long as the
            // month ahead.
            let now = BaseDates.now()
            guard let end = BaseDates.adding(duration, to: now) else { return .error("The duration is too long") }
            return MomentDuration.difference(from: now, to: end, in: name, calendar: BaseDates.calendar).map(BaseValue.number) ?? .null
        default: return .null
        }
    }

    private func fileField(_ name: String, path: String) -> BaseValue {
        let file = query.recordsByPath[path]
        let nsPath = path as NSString
        switch name {
        case "name": return .string(nsPath.lastPathComponent)
        case "basename": return .string((nsPath.lastPathComponent as NSString).deletingPathExtension)
        case "path": return .string(path)
        // Obsidian gives the parent folder's path, and it calls the vault's own folder `/`.
        case "folder": return .string(nsPath.deletingLastPathComponent.isEmpty ? "/" : nsPath.deletingLastPathComponent)
        case "ext": return .string(nsPath.pathExtension)
        case "size": return .number(Double(file?.size ?? 0))
        case "ctime": return file?.created.map(BaseValue.date) ?? .null
        case "mtime": return file?.modified.map(BaseValue.date) ?? .null
        case "tags": return .list(file?.tags.map(BaseValue.string) ?? [])
        case "links": return .list(file?.links.map { .link(BaseLink($0, in: path)) } ?? [])
        case "embeds": return .list(file?.embeds.map { .link(BaseLink($0, in: path)) } ?? [])
        case "backlinks": return .list(query.backlinks(to: path).map(BaseValue.file))
        case "properties": return .object(file?.properties ?? [:])
        case "file": return .file(path)
        default: return .null
        }
    }

    // MARK: Operators

    private func binary(_ operation: String, _ left: BaseValue, _ right: BaseValue) -> BaseValue {
        if case .error = left { return left }
        if case .error = right { return right }
        // Like Obsidian, `<` and friends read text to the right of a date as a date, and of a duration as a duration.
        let right: BaseValue = switch (operation, left, right) {
        case ("==", _, _), ("!=", _, _): right
        case (_, .date, .string(let text)): BaseDates.parseDateText(text).map(BaseValue.date) ?? right
        case (_, .duration, .string(let text)): BaseDuration(text).map(BaseValue.duration) ?? right
        default: right
        }
        switch operation {
        case "==": return .bool(equal(left, right))
        case "!=": return .bool(!equal(left, right))
        case "<": return .bool(left.compare(right) == .orderedAscending)
        case ">": return .bool(left.compare(right) == .orderedDescending)
        case "<=": return .bool([.orderedAscending, .orderedSame].contains(left.compare(right)))
        case ">=": return .bool([.orderedDescending, .orderedSame].contains(left.compare(right)))
        default: return arithmetic(operation, left, right)
        }
    }

    private func arithmetic(_ operation: String, _ left: BaseValue, _ right: BaseValue) -> BaseValue {
        if case .error = left { return left }
        if case .error = right { return right }

        switch (operation, left, right) {
        case ("+", .date(let date), .duration(let duration)): return Self.shifted(date, by: duration)
        case ("-", .date(let date), .duration(let duration)): return Self.shifted(date, by: duration.negated)
        case ("+", .date(let date), .string(let text)):
            return BaseDuration(text).map { Self.shifted(date, by: $0) } ?? .string(left.text + text)
        case ("-", .date(let date), .string(let text)):
            return BaseDuration(text).map { Self.shifted(date, by: $0.negated) } ?? .error("Can't subtract \"\(text)\" from a date")
        case ("-", .date(let lhs), .date(let rhs)): return .duration(BaseDuration(seconds: lhs.timeIntervalSince(rhs)))
        case ("+", .duration(let lhs), .duration(let rhs)): return Self.checked(lhs + rhs)
        case ("-", .duration(let lhs), .duration(let rhs)): return Self.checked(lhs + rhs.negated)
        case ("*", .duration(let duration), .number(let factor)): return Self.checked(duration.multiplied(by: factor))
        case ("/", .duration(let duration), .number(let divisor)):
            guard divisor != 0 else { return .error("Can't divide a duration by 0") }
            return Self.checked(duration.multiplied(by: 1 / divisor))
        case ("+", .list(let lhs), .list(let rhs)): return .list(lhs + rhs)
        case ("+", .string, _), ("+", _, .string), ("+", .url, _), ("+", _, .url): return .string(left.text + right.text)
        // As in Obsidian, arithmetic with a missing value gives nothing, so a row without the property shows an
        // empty cell.
        case (_, .null, _), (_, _, .null): return .null
        default: break
        }

        let problem = "Can't use \(operation) on \(left.text.isEmpty ? "an empty value" : left.text) and \(right.text.isEmpty ? "an empty value" : right.text)"
        guard let lhs = Self.number(left), let rhs = Self.number(right) else { return .error(problem) }
        let result: BaseValue
        switch operation {
        case "+": result = .number(lhs + rhs)
        case "-": result = .number(lhs - rhs)
        case "*": result = .number(lhs * rhs)
        case "/": result = .number(lhs / rhs)
        case "%": result = .number(lhs.truncatingRemainder(dividingBy: rhs))
        default: return .error("Unknown operator \(operation)")
        }
        return result.replacingNaN(with: problem)
    }

    private static func shifted(_ date: Date, by duration: BaseDuration) -> BaseValue {
        BaseDates.adding(duration, to: date).map(BaseValue.date) ?? .error(BaseDates.outOfRange)
    }

    /// A duration that's too long to measure, like one multiplied by Infinity, is an error here rather than
    /// a NaN in the fields read from it later.
    private static func checked(_ duration: BaseDuration?) -> BaseValue {
        guard let duration, duration.milliseconds.isFinite else { return .error("The duration is too long") }
        return .duration(duration)
    }

    private static func number(_ value: BaseValue) -> Double? {
        switch value {
        case .number(let number): number
        case .null: 0
        case .bool(let bool): bool ? 1 : 0
        default: nil
        }
    }

    // MARK: Functions

    private func function(_ name: String, _ arguments: [BaseExpression], locals: [String: BaseValue]) -> BaseValue {
        // `if` only evaluates the branch it takes.
        if name == "if" {
            guard arguments.count >= 2 else { return .error("if() needs a condition and a result") }
            let condition = evaluate(arguments[0], locals: locals)
            if case .error = condition { return condition }
            if condition.isTruthy { return evaluate(arguments[1], locals: locals) }
            return arguments.count > 2 ? evaluate(arguments[2], locals: locals) : .null
        }

        let values = arguments.map { evaluate($0, locals: locals) }
        if let error = values.first(where: { if case .error = $0 { true } else { false } }) { return error }
        let first = values.first ?? .null

        switch name {
        case "today": return .date(BaseDates.today())
        case "now": return .date(BaseDates.now())
        case "date":
            switch first {
            case .date, .null: return first
            // Obsidian leaves the cell empty for text that isn't a date, so `(date(due) - today()).days` is empty too.
            case .string(let text): return BaseDates.parse(text).map(BaseValue.date) ?? .null
            default: return .error("date() reads text, not a \(Self.typeName(first))")
            }
        case "duration":
            if case .duration = first { return first }
            return BaseDuration(first.text).map(BaseValue.duration) ?? .error("\"\(first.text)\" isn't a duration")
        case "number":
            switch first {
            case .null: return .null
            case .date(let date): return .number(date.timeIntervalSince1970 * 1000)
            // Empty text is 0, as in JavaScript, so a formula that gives "" adds nothing to a total.
            case .string(let string): return BaseValue.javaScriptNumber(string).map(BaseValue.number) ?? .error("\"\(string)\" isn't a number")
            default: return Self.number(first).map(BaseValue.number) ?? .error("A \(Self.typeName(first)) isn't a number")
            }
        case "min", "max":
            let numbers = values.compactMap(Self.number)
            guard !numbers.isEmpty else { return .null }
            return .number(name == "min" ? numbers.min()! : numbers.max()!)
        case "list":
            if case .list = first { return first }
            return .list([first])
        case "link":
            let display = values.count > 1 ? Self.linkDisplay(values[1]) : nil
            // A file, or `this`.
            if let path = first.filePath {
                return .link(BaseLink(target: Self.linkTarget(ofPath: path), display: display))
            }
            switch first {
            case .null: return .null
            case .link(var link):
                link.display = display ?? link.display
                return .link(link)
            case .url(let address, let shown): return .url(address, display: display ?? shown)
            default:
                let text = first.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if text.isEmpty { return .null }
                if BaseValue.isWebAddress(text) { return .url(text, display: display) }
                return .link(Self.link(fromText: text, display: display))
            }
        case "file":
            if let path = first.filePath { return .file(path) }
            switch first {
            case .null: return first
            case .link(let link): return resolve(link).map { .file($0.path) } ?? .null
            // A web address isn't a file in the vault.
            case .url: return .null
            default:
                if query.recordsByPath[first.text] != nil { return .file(first.text) }
                return resolve(Self.link(fromText: first.text)).map { .file($0.path) } ?? .null
            }
        case "random": return .number(query.randomNumber(for: record?.item.path))
        case "html": return .html(first.text)
        case "escapeHTML": return first == .null ? .null : .string(Self.escapingHTML(first.text))
        case "image":
            switch first {
            case .null, .image: return first
            case .file(let path): return .image(path)
            case .url(let address, _): return .image(address)
            case .link(let link): return .image(resolve(link)?.path ?? link.target)
            default:
                // A path, a web address, or a link as text, like the `![[capa.png]]` an image property holds.
                var text = first.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if text.isEmpty { return .null }
                if BaseValue.isWebAddress(text) || query.recordsByPath[text] != nil { return .image(text) }
                if text.hasPrefix("!") { text.removeFirst() }
                let link = Self.link(fromText: text)
                return .image(resolve(link)?.path ?? link.target)
            }
        case "icon": return first == .null ? .null : .icon(first.text)
        default: return .error("Unknown function \(name)()")
        }
    }

    // MARK: Methods

    private func method(_ name: String, of receiver: BaseValue, _ arguments: [BaseExpression], locals: [String: BaseValue]) -> BaseValue {
        if case .error = receiver { return receiver }

        // `map`, `filter` and `reduce` run their argument once per element, with `value`, `index` and `acc` set.
        if case .list(let list) = receiver, ["map", "filter", "reduce"].contains(name) {
            return listCallback(name, list, arguments, locals: locals)
        }

        let values = arguments.map { evaluate($0, locals: locals) }
        if let error = values.first(where: { if case .error = $0 { true } else { false } }) { return error }
        let first = values.first ?? .null

        switch name {
        case "isTruthy": return .bool(receiver.isTruthy)
        case "toString": return .string(receiver.text)
        case "isEmpty": return .bool(receiver.isEmpty)
        case "isType": return .bool(Self.typeName(receiver) == first.text.lowercased())
        default: break
        }

        switch receiver {
        case .string(let string), .url(let string, _): return stringMethod(name, string, values)
        case .number(let number): return numberMethod(name, number, values)
        case .list(let list): return listMethod(name, list, values)
        case .date(let date): return dateMethod(name, date, values)
        case .file(let path): return fileMethod(name, path: path, values)
        case .link(let link):
            switch name {
            case "asFile": return resolve(link).map { .file($0.path) } ?? .null
            case "linksTo":
                // Whether the note the link points to has a link to the file, as Obsidian defines it.
                guard let linked = resolve(link) else { return .bool(false) }
                return fileMethod("hasLink", path: linked.path, values)
            default: break
            }
        case .object(let object):
            switch name {
            case "keys": return .list(object.keys.sorted().map(BaseValue.string))
            case "values": return .list(object.keys.sorted().map { object[$0]! })
            default: break
            }
        case .regex(let pattern, let flags) where name == "matches":
            guard let regex = Self.regularExpression(pattern, flags) else { return .error("Invalid regular expression \(receiver.text)") }
            let text = first.text
            return .bool(regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil)
        case .null:
            // Methods on a missing property give nothing back, so `nota.round()` on an empty cell stays empty.
            return .null
        default: break
        }
        return .error("Unknown method \(name)() on \(Self.typeName(receiver))")
    }

    private func stringMethod(_ name: String, _ string: String, _ values: [BaseValue]) -> BaseValue {
        let texts = values.map(\.text)
        let first = texts.first ?? ""
        switch name {
        case "contains": return .bool(string.contains(first))
        case "containsAll": return .bool(texts.allSatisfy(string.contains))
        case "containsAny": return .bool(texts.contains(where: string.contains))
        case "startsWith": return .bool(string.hasPrefix(first))
        case "endsWith": return .bool(string.hasSuffix(first))
        case "lower": return .string(string.lowercased())
        case "title": return .string(Self.titleCased(string))
        case "trim": return .string(string.trimmingCharacters(in: .whitespacesAndNewlines))
        case "reverse": return .string(String(string.reversed()))
        case "repeat":
            guard let count = Self.integer(values.first), (0...10_000).contains(count) else {
                return .error("repeat() needs a count from 0 to 10000")
            }
            return .string(String(repeating: string, count: count))
        case "replace", "replaceAll":
            guard values.count == 2 else { return .string(string) }
            if case .regex(let pattern, let flags) = values[0] {
                // As in JavaScript, a regex replaces every match only with the `g` flag, or in replaceAll.
                guard let regex = Self.regularExpression(pattern, flags) else { return .error("Invalid regular expression \(values[0].text)") }
                let whole = NSRange(string.startIndex..., in: string)
                let template = Self.template(fromJavaScript: texts[1])
                if name == "replaceAll" || flags.contains("g") {
                    return .string(regex.stringByReplacingMatches(in: string, range: whole, withTemplate: template))
                }
                guard let match = regex.firstMatch(in: string, range: whole),
                      let range = Range(match.range, in: string) else { return .string(string) }
                let replacement = regex.replacementString(for: match, in: string, offset: 0, template: template)
                return .string(string.replacingCharacters(in: range, with: replacement))
            }
            // Unlike JavaScript's, Obsidian's `replace` replaces every match of a text pattern.
            return .string(string.replacingOccurrences(of: texts[0], with: texts[1]))
        case "slice":
            let characters = Array(string)
            return .string(String(Self.slice(characters, values)))
        case "split":
            var parts: [BaseValue]
            if case .regex(let pattern, let flags) = values.first {
                guard let regex = Self.regularExpression(pattern, flags) else { return .error("Invalid regular expression \(values[0].text)") }
                var start = string.startIndex
                parts = []
                for match in regex.matches(in: string, range: NSRange(string.startIndex..., in: string)) {
                    guard let range = Range(match.range, in: string) else { continue }
                    parts.append(.string(String(string[start..<range.lowerBound])))
                    start = range.upperBound
                }
                parts.append(.string(String(string[start...])))
            } else {
                parts = string.components(separatedBy: first).map(BaseValue.string)
            }
            if let limit = Self.integer(values.dropFirst().first) { parts = Array(parts.prefix(max(limit, 0))) }
            return .list(parts)
        default: return .error("Unknown method \(name)() on string")
        }
    }

    private func numberMethod(_ name: String, _ number: Double, _ values: [BaseValue]) -> BaseValue {
        let digits = min(max(Self.integer(values.first) ?? 0, 0), 20)
        switch name {
        case "abs": return .number(abs(number))
        case "ceil": return .number(number.rounded(.up))
        case "floor": return .number(number.rounded(.down))
        case "round":
            let scale = pow(10, Double(digits))
            return .number((number * scale).rounded() / scale)
        case "toFixed": return .string(number.isFinite ? String(format: "%.\(digits)f", number) : BaseValue.plain(number))
        default: return .error("Unknown method \(name)() on number")
        }
    }

    private func listMethod(_ name: String, _ list: [BaseValue], _ values: [BaseValue]) -> BaseValue {
        let first = values.first ?? .null
        switch name {
        case "contains": return .bool(contains(first, in: list))
        case "containsAll": return .bool(values.allSatisfy { contains($0, in: list) })
        case "containsAny": return .bool(values.contains { contains($0, in: list) })
        case "join": return .string(list.map(\.text).joined(separator: first.text))
        case "reverse": return .list(list.reversed())
        case "slice": return .list(Array(Self.slice(list, values)))
        case "sort": return .list(list.sorted { $0.compare($1) == .orderedAscending })
        case "unique": return .list(unique(list))
        case "flat": return .list(list.flatMap { if case .list(let inner) = $0 { inner } else { [$0] } })
        case "earliest", "latest":
            // Like the summaries of the same name, which custom summaries call as `values.earliest()`.
            let dates = list.compactMap { if case .date(let date) = $0 { date } else { nil } }
            return (name == "earliest" ? dates.min() : dates.max()).map(BaseValue.date) ?? .null
        case "sum":
            return BaseValue.number(list.compactMap { if case .number(let number) = $0 { number } else { nil } }.reduce(0, +))
                .replacingNaN(with: "The sum isn't a number")
        case "mean":
            // Not in the function list, but the docs' own custom summary example uses it.
            let numbers = list.compactMap { if case .number(let number) = $0 { number } else { nil } }
            return numbers.isEmpty ? .null : BaseValue.number(numbers.reduce(0, +) / Double(numbers.count))
                .replacingNaN(with: "The mean isn't a number")
        default: return .error("Unknown method \(name)() on list")
        }
    }

    private func listCallback(_ name: String, _ list: [BaseValue], _ arguments: [BaseExpression], locals: [String: BaseValue]) -> BaseValue {
        guard let body = arguments.first else { return .error("\(name)() needs an expression") }
        func scope(_ value: BaseValue, _ index: Int) -> [String: BaseValue] {
            locals.merging(["value": value, "index": .number(Double(index))]) { _, new in new }
        }
        // When one item fails, the whole call fails, so a total over `map` can't skip a value it couldn't read.
        switch name {
        case "map":
            let mapped = list.enumerated().map { evaluate(body, locals: scope($1, $0)) }
            return mapped.first(where: \.isError) ?? .list(mapped)
        case "filter":
            var kept: [BaseValue] = []
            for (index, value) in list.enumerated() {
                let keep = evaluate(body, locals: scope(value, index))
                if keep.isError { return keep }
                if keep.isTruthy { kept.append(value) }
            }
            return .list(kept)
        default:
            var accumulator = arguments.count > 1 ? evaluate(arguments[1], locals: locals) : .null
            for (index, value) in list.enumerated() {
                accumulator = evaluate(body, locals: scope(value, index).merging(["acc": accumulator]) { _, new in new })
            }
            return accumulator
        }
    }

    private func dateMethod(_ name: String, _ date: Date, _ values: [BaseValue]) -> BaseValue {
        switch name {
        case "date": return .date(BaseDates.calendar.startOfDay(for: date))
        case "time": return .string(BaseDates.format(date, "HH:mm:ss"))
        case "format": return .string(BaseDates.format(date, values.first?.text ?? "YYYY-MM-DD"))
        case "relative": return .string(MomentDuration.fromNow(date, now: BaseDates.now(), calendar: BaseDates.calendar))
        default: return .error("Unknown method \(name)() on date")
        }
    }

    private func fileMethod(_ name: String, path: String, _ values: [BaseValue]) -> BaseValue {
        let file = query.recordsByPath[path]
        switch name {
        case "hasTag":
            let tags = (file?.tags ?? []).map { $0.dropFirst().lowercased() }
            let wanted = values.map { $0.text.hasPrefix("#") ? String($0.text.dropFirst()).lowercased() : $0.text.lowercased() }
            // Nested tags count: `#ficcao/cientifica` has the tag `ficcao`.
            return .bool(wanted.contains { tag in tags.contains { $0 == tag || $0.hasPrefix(tag + "/") } })
        case "inFolder":
            let folder = values.first?.text.trimmingCharacters(in: CharacterSet(charactersIn: "/")) ?? ""
            return .bool(LinkResolver.normalized(path).hasPrefix(LinkResolver.normalized(folder) + "/"))
        case "hasProperty":
            return .bool(file?.properties[values.first?.text ?? ""] != nil)
        case "hasLink":
            let targetPath: String? = switch values.first {
            case .link(let link): resolve(link)?.path
            case .string(let text): query.recordsByPath[text] != nil ? text : resolve(Self.link(fromText: text))?.path
            case let value?: value.filePath
            case nil: nil
            }
            guard let targetPath, let file else { return .bool(false) }
            // Embeds count, as in the backlinks pane, which `file.hasLink(this.file)` stands in for in Obsidian's
            // help. The file's own links resolve from where they're written.
            return .bool((file.links + file.embeds).contains { query.resolver.resolve($0, from: path)?.path == targetPath })
        case "asLink":
            return .link(BaseLink(target: Self.linkTarget(ofPath: path), display: values.first.flatMap(Self.linkDisplay)))
        default:
            return .error("Unknown method \(name)() on file")
        }
    }

    // MARK: Links

    /// The file a link points to, the way a click on the link goes in the note it's written in, or else in
    /// the row's note. A link with no target points to its own note only when it names a heading, as
    /// `[[#Enredo]]` does, so a property a template left empty points nowhere.
    func resolve(_ link: BaseLink) -> VaultItem? {
        if let indexed = link.indexed, let source = link.source { return query.resolver.resolve(indexed, from: source) }
        if link.subpath == nil, link.target.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return nil }
        guard let source = link.source ?? record?.item.path else { return query.resolver.resolve(link.wikiLink) }
        return query.resolver.resolve(link.wikiLink, from: source)
    }

    /// The items, minus each one that `==` finds equal to an earlier item. Each link resolves once, since
    /// `file.links` or a summary over a column of links would otherwise resolve both sides of every pair.
    private func unique(_ items: [BaseValue]) -> [BaseValue] {
        let paths = items.map { item -> String? in if case .link(let link) = item { resolve(link)?.path } else { nil } }

        // Links and files are equal exactly when they point to the same file, or, for links that point
        // nowhere, when they're written the same, so a set finds the repeats.
        let keys = zip(items, paths).compactMap { item, path -> String? in
            switch item {
            case .link(let link): path.map { "file:" + $0 } ?? "link:" + link.writtenTarget
            case .file(let path): "file:" + path
            default: nil
            }
        }
        if keys.count == items.count {
            var seen: Set<String> = []
            return zip(items, keys).filter { seen.insert($1).inserted }.map(\.0)
        }

        var kept: [Int] = []
        for (index, item) in items.enumerated() {
            let isRepeated = kept.contains { keptIndex in
                // `equals` asks for the path of one of the two links it compares.
                items[keptIndex].equals(item) { link in items[keptIndex] == .link(link) ? paths[keptIndex] : paths[index] }
            }
            if !isRepeated { kept.append(index) }
        }
        return kept.map { items[$0] }
    }

    /// Whether an item in `items` equals `value`. A link in `value` is the same for every item, so it
    /// resolves once.
    private func contains(_ value: BaseValue, in items: [BaseValue]) -> Bool {
        guard case .link(let wanted) = value else { return items.contains { equal($0, value) } }
        let wantedPath = resolve(wanted)?.path
        return items.contains { $0.equals(value) { $0 == wanted ? wantedPath : resolve($0)?.path } }
    }

    /// `==`, where a link stands for the file it points to.
    private func equal(_ lhs: BaseValue, _ rhs: BaseValue) -> Bool {
        lhs.equals(rhs) { resolve($0)?.path }
    }

    /// What `link()` reads: a path like `Leituras/Duna`, with a heading after `#` if it has one, or a whole
    /// wikilink, `[[Duna|o livro]]`, whose brackets go.
    static func link(fromText text: String, display: BaseLink.Display? = nil) -> BaseLink {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var link: BaseLink
        if let match = InlineScanner.matches(in: text).first, match.range == text.startIndex..<text.endIndex,
           case .wikiLink(let wikiLink) = match.kind {
            link = BaseLink(wikiLink)
        } else {
            link = BaseLink(WikiLink(inner: text[...], isEmbed: false))
        }
        link.display = display ?? link.display
        return link
    }

    /// The target a link to the file at `path` gets: notes without `.md`, attachments with their extension.
    static func linkTarget(ofPath path: String) -> String {
        path.lowercased().hasSuffix(".md") ? String(path.dropLast(3)) : path
    }

    /// The text a link shows instead of its target. Without one, as with `null`, it shows its target.
    static func linkDisplay(_ value: BaseValue) -> BaseLink.Display? {
        switch value {
        case .null: nil
        case .icon(let name): .icon(name)
        default: .text(value.text)
        }
    }

    // MARK: Helpers

    /// Each word's first letter in uppercase and the rest as written, so "hello wORLD" becomes "Hello WORLD".
    /// A word starts after a blank, at its first letter, so "(olá) são-paulo" becomes "(Olá) São-paulo".
    static func titleCased(_ string: String) -> String {
        var result = ""
        var atWordStart = true
        for character in string {
            if character.isWhitespace {
                atWordStart = true
            } else if atWordStart, character.isLetter {
                result += character.uppercased()
                atWordStart = false
                continue
            } else if character.isLetter || character.isNumber {
                atWordStart = false
            }
            result.append(character)
        }
        return result
    }

    /// The text with the characters HTML reads as markup escaped, so it shows as written inside `html()`.
    static func escapingHTML(_ text: String) -> String {
        let entities: [Character: String] = ["&": "&amp;", "<": "&lt;", ">": "&gt;", "\"": "&quot;", "'": "&#39;"]
        return text.reduce(into: "") { escaped, character in
            escaped += entities[character] ?? String(character)
        }
    }

    /// JavaScript's `i`, `m` and `s` flags as options. `replace` reads the `g` flag itself.
    static func regularExpression(_ pattern: String, _ flags: String) -> NSRegularExpression? {
        var options: NSRegularExpression.Options = []
        if flags.contains("i") { options.insert(.caseInsensitive) }
        if flags.contains("m") { options.insert(.anchorsMatchLines) }
        if flags.contains("s") { options.insert(.dotMatchesLineSeparators) }
        return try? NSRegularExpression(pattern: pattern, options: options)
    }

    /// A JavaScript replacement (`$1`, `$&`, `$$`) as an `NSRegularExpression` template, where a backslash escapes.
    static func template(fromJavaScript replacement: String) -> String {
        var template = ""
        var rest = replacement[...]
        while let character = rest.popFirst() {
            switch (character, rest.first) {
            case ("\\", _): template += "\\\\"
            case ("$", "$"): rest.removeFirst(); template += "\\$"
            case ("$", "&"): rest.removeFirst(); template += "$0"
            case ("$", let next?) where next.isNumber: template += "$"
            case ("$", _): template += "\\$"
            default: template.append(character)
            }
        }
        return template
    }

    private static func typeName(_ value: BaseValue) -> String {
        switch value {
        case .null: "null"
        case .bool: "boolean"
        case .number: "number"
        case .string: "string"
        case .date: "date"
        case .duration: "duration"
        case .list: "list"
        case .link: "link"
        case .url: "url"
        case .file: "file"
        case .image: "image"
        case .icon: "icon"
        case .object: "object"
        case .regex: "regexp"
        case .html: "html"
        case .error: "error"
        }
    }

    /// Whole numbers for counts and positions. Infinity and NaN (a missing value divided by zero, say)
    /// give `nil`, since converting them to `Int` would crash.
    static func integer(_ value: BaseValue?) -> Int? {
        guard case .number(let number) = value, number.isFinite, abs(number) < 1e9 else { return nil }
        return Int(number)
    }

    /// JavaScript's `slice`: negative positions count from the end.
    private static func slice<Element>(_ items: [Element], _ values: [BaseValue]) -> ArraySlice<Element> {
        func position(_ value: BaseValue?, default fallback: Int) -> Int {
            guard let index = integer(value) else { return fallback }
            return min(max(index < 0 ? items.count + index : index, 0), items.count)
        }
        let start = position(values.first, default: 0)
        let end = position(values.dropFirst().first, default: items.count)
        return start < end ? items[start..<end] : []
    }
}
