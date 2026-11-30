import Foundation
import Yams

/// Which filters the toolbar's Filter popover edits: the base's own, which every view applies, or one view's.
public enum BaseFilterScope: Hashable, Sendable {
    case allViews
    case view(Int)

    var path: YAMLPath {
        switch self {
        case .allViews: ["filters"]
        case .view(let index): ["views", .index(index), "filters"]
        }
    }
}

/// All, Any or None of the conditions in a filter group, written `and`, `or` and `not`.
public enum BaseFilterConjunction: String, CaseIterable, Sendable {
    case and, or, not
}

/// A filter as the Filter popover shows it, read straight from the YAML so that every item keeps its place in
/// the file, even one the app can't read.
public indirect enum BaseFilterItem: Equatable, Sendable {
    /// A condition written as an expression, like `status == "todo"`.
    case condition(String)
    case group(BaseFilterConjunction, [BaseFilterItem])
    /// Something else, shown as it's written so it can be removed.
    case unreadable(String)
}

extension BaseFilterItem {
    /// The filters `scope` has in a base's text, or `nil` when it has none.
    public static func filters(in yaml: String, scope: BaseFilterScope) throws(BaseError) -> BaseFilterItem? {
        let root = try BaseFileWriter.tree(of: yaml)
        return Node.mapping(root).node(at: scope.path[...]).flatMap { node in node.null == nil ? item(node) : nil }
    }

    /// The item at `path`, item indexes from the top group. A filter written as one condition is item 0 of the
    /// top group, as the Filter popover shows it.
    public func item(at path: [Int]) -> BaseFilterItem? {
        guard let index = path.first else { return self }
        switch self {
        case .group(_, let items): return items.indices.contains(index) ? items[index].item(at: Array(path.dropFirst())) : nil
        default: return path == [0] ? self : nil
        }
    }

    private static func item(_ node: Node) -> BaseFilterItem {
        if let scalar = node.scalar, node.tag.rawValue == Tag.Name.str.rawValue {
            return .condition(scalar.string)
        }
        guard let mapping = node.mapping, mapping.count == 1, let (key, value) = mapping.first,
              let conjunction = key.string.flatMap(BaseFilterConjunction.init(rawValue:)), let items = value.sequence else {
            return .unreadable(YAMLText.flow(node))
        }
        return .group(conjunction, items.map(item))
    }
}

// MARK: - Conditions

/// One condition of the Filter popover as a property, an operator and a value, like `status == "todo"`. Only
/// an expression that this prints back exactly reads as one, so a filter written by hand stays as written.
public struct BaseFilterCondition: Equatable, Sendable {
    public enum Operator: String, CaseIterable, Sendable {
        case equals, notEquals, contains, notContains, startsWith, endsWith
        case lessThan, lessThanOrEqual, greaterThan, greaterThanOrEqual
        case isEmpty, isNotEmpty
        /// `file.inFolder(...)`, `file.hasTag(...)` and `file.hasLink(...)`.
        case inFolder, hasTag, hasLink

        public var takesValue: Bool { self != .isEmpty && self != .isNotEmpty }

        /// The operators that fit a property of `type`. The file functions go with the file fields they read.
        public static func choices(for property: String, type: PropertyType?) -> [Operator] {
            let empty: [Operator] = [.isEmpty, .isNotEmpty]
            switch property {
            case "file.folder", "file.path": return [.inFolder, .equals, .notEquals, .contains, .notContains, .startsWith, .endsWith]
            case "file.tags": return [.hasTag, .contains, .notContains] + empty
            case "file.links": return [.hasLink, .contains, .notContains] + empty
            default: break
            }
            switch type {
            case .number, .date, .dateTime:
                return [.equals, .notEquals, .lessThan, .lessThanOrEqual, .greaterThan, .greaterThanOrEqual] + empty
            case .checkbox:
                return [.equals, .notEquals]
            case .list, .tags:
                return [.contains, .notContains] + empty
            case .text, nil:
                return [.equals, .notEquals, .contains, .notContains, .startsWith, .endsWith] + empty
            }
        }

        fileprivate var symbol: String? {
            switch self {
            case .equals: "=="
            case .notEquals: "!="
            case .lessThan: "<"
            case .lessThanOrEqual: "<="
            case .greaterThan: ">"
            case .greaterThanOrEqual: ">="
            default: nil
            }
        }

        fileprivate var method: String? {
            switch self {
            case .contains, .notContains: "contains"
            case .startsWith: "startsWith"
            case .endsWith: "endsWith"
            case .isEmpty, .isNotEmpty: "isEmpty"
            case .inFolder: "inFolder"
            case .hasTag: "hasTag"
            case .hasLink: "hasLink"
            default: nil
            }
        }

    }

    /// What a condition compares with, written as a formula literal.
    public enum Value: Equatable, Sendable {
        case text(String)
        case number(Double)
        case boolean(Bool)
        /// `date("2026-01-31")`.
        case date(String)

        /// The value as a field shows it.
        public var editingText: String {
            switch self {
            case .text(let text), .date(let text): text
            case .number(let number): BaseValue.plain(number)
            case .boolean(let bool): bool ? "true" : "false"
            }
        }

        /// Reads text typed in the value field the way a property of `type` holds it. `nil` for text that isn't
        /// a number, `true` or `false`, or a date, when the type asks for one, so a typo isn't saved as a filter
        /// that means something else.
        public init?(typed text: String, for type: PropertyType?) {
            let trimmed = text.trimmingCharacters(in: .whitespaces)
            switch type {
            case .number:
                guard let number = Double(trimmed) else { return nil }
                self = .number(number)
            case .checkbox:
                guard let bool = ["true": true, "false": false][trimmed.lowercased()] else { return nil }
                self = .boolean(bool)
            case .date, .dateTime:
                guard BaseDates.parse(trimmed) != nil else { return nil }
                self = .date(trimmed)
            default:
                self = .text(text)
            }
        }

        /// The value carried over to a property of `type`, as when a condition's property changes: kept when it
        /// fits, read from its text when that works, and otherwise a starting value of that type.
        public func converted(to type: PropertyType?) -> Value {
            switch (type, self) {
            case (.number, .number), (.checkbox, .boolean), (.date, .date), (.dateTime, .date): return self
            case (.number, _): return Value(typed: editingText, for: .number) ?? .number(0)
            case (.checkbox, _): return Value(typed: editingText, for: .checkbox) ?? .boolean(true)
            case (.date, _), (.dateTime, _):
                return Value(typed: editingText, for: type) ?? .date(BaseDates.format(BaseDates.today(), "YYYY-MM-DD"))
            case (_, .text): return self
            default: return .text(editingText)
            }
        }

        /// The date a `date(...)` value names, for a date picker. `nil` for another value or text `date()` can't read.
        public var date: Date? {
            if case .date(let text) = self { BaseDates.parse(text) } else { nil }
        }

        /// `date("2026-01-31")`, or with the time for `withTime`: `date("2026-01-31 14:30")`.
        public static func date(_ date: Date, withTime: Bool) -> Value {
            .date(BaseDates.format(date, withTime ? "YYYY-MM-DD HH:mm" : "YYYY-MM-DD"))
        }

        var source: String {
            switch self {
            case .text(let text): Self.quoted(text)
            case .number(let number): BaseValue.plain(number)
            case .boolean(let bool): bool ? "true" : "false"
            case .date(let text): "date(" + Self.quoted(text) + ")"
            }
        }

        static func quoted(_ text: String) -> String {
            "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
                .replacingOccurrences(of: "\n", with: "\\n") + "\""
        }
    }

    /// The column key: `status`, `formula.total` or `file.name`.
    public var property: String {
        didSet { reference = Self.reference(for: property) }
    }
    public var op: Operator
    /// `nil` for the operators that take none.
    public var value: Value?
    /// How the expression names the property, as written: `status`, `note.status` or `note["due date"]`.
    private var reference: String

    public init(property: String, op: Operator, value: Value?) {
        self.property = property
        self.op = op
        self.value = value
        reference = Self.reference(for: property)
    }

    /// The condition `expression` writes, when this prints it back exactly. `nil` for anything else.
    public init?(parsing expression: String) {
        guard let condition = Self.reading(expression), condition.expression == expression else { return nil }
        self = condition
    }

    /// The condition `expression` has, written any way: `status == 'todo'` as well as `status == "todo"`.
    static func reading(_ expression: String) -> BaseFilterCondition? {
        (try? BaseExpression.parse(expression)).flatMap(condition)
    }

    public var expression: String {
        let value = value?.source ?? "\"\""
        switch op {
        case .inFolder, .hasTag, .hasLink:
            return "file.\(op.method!)(\(value))"
        case .isEmpty, .isNotEmpty:
            return (op == .isNotEmpty ? "!" : "") + "\(reference).isEmpty()"
        case .contains, .notContains, .startsWith, .endsWith:
            return (op == .notContains ? "!" : "") + "\(reference).\(op.method!)(\(value))"
        case .equals, .notEquals, .lessThan, .lessThanOrEqual, .greaterThan, .greaterThanOrEqual:
            return "\(reference) \(op.symbol!) \(value)"
        }
    }

    static func condition(in expression: BaseExpression) -> BaseFilterCondition? {
        switch expression {
        case .binary(let symbol, let left, let right):
            guard let op = Operator.allCases.first(where: { $0.symbol == symbol }), let (property, reference) = property(left),
                  let value = value(right) else { return nil }
            return BaseFilterCondition(property: property, op: op, value: value, reference: reference)
        case .unary("!", let operand):
            guard var condition = condition(in: operand), condition.op == .contains || condition.op == .isEmpty else { return nil }
            condition.op = condition.op == .contains ? .notContains : .isNotEmpty
            return condition
        case .call(.member(.identifier("file"), let method), let arguments):
            let fileOps: [Operator: String] = [.inFolder: "file.folder", .hasTag: "file.tags", .hasLink: "file.links"]
            guard let op = fileOps.keys.first(where: { $0.method == method }), arguments.count == 1,
                  let value = value(arguments[0]) else { return nil }
            return BaseFilterCondition(property: fileOps[op]!, op: op, value: value)
        case .call(.member(let receiver, let method), let arguments):
            guard let (property, reference) = property(receiver) else { return nil }
            if method == "isEmpty", arguments.isEmpty {
                return BaseFilterCondition(property: property, op: .isEmpty, value: nil, reference: reference)
            }
            guard let op = [Operator.contains, .startsWith, .endsWith].first(where: { $0.method == method }), arguments.count == 1,
                  let value = value(arguments[0]) else { return nil }
            return BaseFilterCondition(property: property, op: op, value: value, reference: reference)
        default:
            return nil
        }
    }

    private init(property: String, op: Operator, value: Value?, reference: String) {
        self.init(property: property, op: op, value: value)
        self.reference = reference
    }

    /// The column key a property reference names, and the reference as written.
    private static func property(_ expression: BaseExpression) -> (String, String)? {
        switch expression {
        case .identifier(let name) where !["file", "formula", "note", "this", "true", "false", "null"].contains(name):
            return (name, name)
        case .member(.identifier("note"), let name):
            return (name, "note." + name)
        case .member(.identifier(let root), let name) where root == "file" || root == "formula":
            return (root + "." + name, root + "." + name)
        case .index(.identifier(let root), .literal(.string(let name))) where root == "note" || root == "formula":
            return (root == "note" ? name : "formula." + name, root + "[" + Value.quoted(name) + "]")
        default:
            return nil
        }
    }

    private static func value(_ expression: BaseExpression) -> Value? {
        switch expression {
        case .literal(.string(let text)): .text(text)
        case .literal(.number(let number)): .number(number)
        case .unary("-", .literal(.number(let number))): .number(-number)
        case .literal(.bool(let bool)): .boolean(bool)
        case .call(.identifier("date"), let arguments):
            if arguments.count == 1, case .literal(.string(let text)) = arguments[0] { .date(text) } else { nil }
        default: nil
        }
    }

    /// The shortest way to name a property in a formula.
    static func reference(for key: String) -> String {
        func isName(_ text: Substring) -> Bool {
            guard let first = text.first, first.isLetter || first == "_" || first == "$" else { return false }
            return text.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "$" }
        }
        for root in ["file", "formula"] where key.hasPrefix(root + ".") {
            let name = key.dropFirst(root.count + 1)
            return isName(name) ? key : root + "[" + Value.quoted(String(name)) + "]"
        }
        let reserved = ["file", "formula", "note", "this", "true", "false", "null"]
        return isName(Substring(key)) && !reserved.contains(key) ? key : "note[" + Value.quoted(key) + "]"
    }
}

// MARK: - Writing filters

extension BaseFileWriter {
    /// Adds a condition at the end of the group at `group`, a list of item indexes from the top group. A base
    /// with no filters there gets an All group, as Obsidian starts one.
    public static func addingFilter(_ expression: String, toGroup group: [Int], scope: BaseFilterScope, of original: String) throws(BaseError) -> String {
        try addingFilterItem(.text(expression), toGroup: group, scope: scope, of: original)
    }

    /// Adds an empty All group at the end of the group at `group`.
    public static func addingFilterGroup(toGroup group: [Int], scope: BaseFilterScope, of original: String) throws(BaseError) -> String {
        try addingFilterItem(.mapping([("and", .sequence([]))]), toGroup: group, scope: scope, of: original)
    }

    /// Replaces the condition at `item` with `expression`.
    public static func settingFilter(_ expression: String, at item: [Int], scope: BaseFilterScope, of original: String) throws(BaseError) -> String {
        let filters = try BaseFilterItem.filters(in: original, scope: scope)
        if case .condition = filters, item == [0] {
            return try write(original) { root throws(BaseError) in SetChange(scope.path, to: .text(expression), in: root) }.text
        }
        let path = try yamlPath(of: item, in: filters, scope: scope)
        return try write(original) { root throws(BaseError) in SetChange(path, to: .text(expression), in: root) }.text
    }

    /// Removes the condition or group at `item`. Removing the last item of the top group removes the filters.
    public static func removingFilter(at item: [Int], scope: BaseFilterScope, of original: String) throws(BaseError) -> String {
        let filters = try BaseFilterItem.filters(in: original, scope: scope)
        let removesAll: Bool = switch filters {
        // Filters the popover can't read show as the only item of the top group.
        case .condition, .unreadable: item == [0]
        case .group(_, let items): item.count == 1 && items.count == 1 && item[0] == 0
        default: false
        }
        if removesAll {
            return try write(original) { _ throws(BaseError) in RemoveKeyChange(path: scope.path) }.text
        }
        guard let index = item.last else { throw .invalidFile("There's no filter to remove.") }
        let list = try listPath(ofGroup: Array(item.dropLast()), in: filters, scope: scope)
        return try write(original) { _ throws(BaseError) in RemoveItemChange(path: list, index: index, whenEmpty: .keepEmptyList) }.text
    }

    /// Makes the group at `group` need all, any or none of its items.
    public static func settingConjunction(_ conjunction: BaseFilterConjunction, ofGroup group: [Int], scope: BaseFilterScope, of original: String) throws(BaseError) -> String {
        let filters = try BaseFilterItem.filters(in: original, scope: scope)
        if case .condition(let expression) = filters, group.isEmpty {
            let wrapped = Node.mapping([(conjunction.rawValue, .sequence([.text(expression)]))])
            return try write(original) { root throws(BaseError) in SetChange(scope.path, to: wrapped, in: root) }.text
        }
        guard case .group(let current, _) = try item(at: group, in: filters) else { throw .invalidFile("There's no filter group there.") }
        guard current != conjunction else { return original }
        let path = try yamlPath(of: group, in: filters, scope: scope) + [.key(current.rawValue)]
        return try write(original) { _ throws(BaseError) in try RenameKeyChange(path, to: conjunction.rawValue) }.text
    }

    private static func addingFilterItem(_ value: Node, toGroup group: [Int], scope: BaseFilterScope, of original: String) throws(BaseError) -> String {
        if case .view(let index) = scope, !(try BaseFile.parse(original).views.indices.contains(index)) {
            throw .invalidFile("This base has no view \(index + 1) to change.")
        }
        let filters = try BaseFilterItem.filters(in: original, scope: scope)
        switch filters {
        case nil:
            return try write(original) { root throws(BaseError) in SetChange(scope.path, to: .mapping([("and", .sequence([value]))]), in: root) }.text
        case .condition(let expression) where group.isEmpty:
            let wrapped = Node.mapping([("and", .sequence([.text(expression), value]))])
            return try write(original) { root throws(BaseError) in SetChange(scope.path, to: wrapped, in: root) }.text
        default:
            let list = try listPath(ofGroup: group, in: filters, scope: scope)
            return try write(original) { _ throws(BaseError) in InsertItemChange(path: list, index: nil, value: value) }.text
        }
    }

    /// The YAML path of the item at `indexes`: through each group's `and`, `or` or `not` to the item.
    private static func yamlPath(of indexes: [Int], in filters: BaseFilterItem?, scope: BaseFilterScope) throws(BaseError) -> YAMLPath {
        var path = scope.path
        var item = filters
        for index in indexes {
            guard case .group(let conjunction, let items)? = item, items.indices.contains(index) else {
                throw .invalidFile("The filters have changed. Try again.")
            }
            path += [.key(conjunction.rawValue), .index(index)]
            item = items[index]
        }
        return path
    }

    private static func listPath(ofGroup group: [Int], in filters: BaseFilterItem?, scope: BaseFilterScope) throws(BaseError) -> YAMLPath {
        guard case .group(let conjunction, _) = try item(at: group, in: filters) else { throw .invalidFile("There's no filter group there.") }
        return try yamlPath(of: group, in: filters, scope: scope) + [.key(conjunction.rawValue)]
    }

    private static func item(at indexes: [Int], in filters: BaseFilterItem?) throws(BaseError) -> BaseFilterItem {
        var item = filters
        for index in indexes {
            guard case .group(_, let items)? = item, items.indices.contains(index) else { throw .invalidFile("The filters have changed. Try again.") }
            item = items[index]
        }
        guard let item else { throw .invalidFile("There's no filter there.") }
        return item
    }
}
