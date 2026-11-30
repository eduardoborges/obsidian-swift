import Foundation

/// What the New button puts in a note so that it shows in the view it's made from: a folder that a
/// `file.inFolder` filter asks for, and the properties that equality filters like `status == "todo"` ask for.
/// Only filters every note must pass count, those at the top or under `and`, in the base and in the view.
public struct BaseNewNote: Equatable, Sendable {
    public struct Property: Equatable, Sendable {
        public let key: String
        public let value: BaseValue
    }

    /// Relative to the vault. `nil` when no filter names one.
    public var folder: String?
    public var properties: [Property]
}

extension BaseFile {
    public func newNote(forView index: Int) -> BaseNewNote {
        var note = BaseNewNote(folder: nil, properties: [])
        let filters = [self.filters, views.indices.contains(index) ? views[index].filters : nil].compactMap(\.self)
        for expression in filters.flatMap(\.requiredExpressions) {
            guard let condition = BaseFilterCondition.reading(expression), let value = condition.value else { continue }
            switch (condition.op, condition.property) {
            case (.inFolder, _), (.equals, "file.folder"):
                if note.folder == nil, case .text(let folder) = value {
                    note.folder = folder.split(separator: "/").joined(separator: "/")
                }
            case (.equals, let key) where BaseTable.Column(key: key, title: key).isProperty:
                guard !note.properties.contains(where: { $0.key == key }) else { continue }
                note.properties.append(.init(key: key, value: value.propertyValue))
            default:
                continue
            }
        }
        return note
    }
}

private extension BaseFile.Filter {
    /// The expressions every note has to pass: this one, or those under `and`, all the way down.
    var requiredExpressions: [String] {
        switch self {
        case .expression(let expression): [expression]
        case .and(let filters): filters.flatMap(\.requiredExpressions)
        case .or, .not: []
        }
    }
}

private extension BaseFilterCondition.Value {
    var propertyValue: BaseValue {
        switch self {
        case .text(let text): .string(text)
        case .date(let text): BaseDates.parse(text).map(BaseValue.date) ?? .string(text)
        case .number(let number): .number(number)
        case .boolean(let bool): .bool(bool)
        }
    }
}
