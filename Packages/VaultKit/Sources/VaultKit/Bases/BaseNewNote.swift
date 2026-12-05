import Foundation

/// What the New button puts in a note so that it shows in the view it's made from: a folder that a
/// `file.inFolder` filter asks for, the properties that equality filters like `status == "todo"` ask for, and
/// an empty property for each `file.hasProperty(...)`, as Obsidian adds them. Only filters every note must pass
/// count, those at the top, under `and` or joined by `&&`, in the base and in the view.
public struct BaseNewNote: Equatable, Sendable {
    public struct Property: Equatable, Sendable {
        public let key: String
        public let value: BaseValue

        public init(key: String, value: BaseValue) {
            self.key = key
            self.value = value
        }
    }

    /// Relative to the vault. `nil` when no filter names one.
    public var folder: String?
    public var properties: [Property]

    /// The name the table's New row gives its note: the day of `date` in local time, as in `2026-12-04`, so a row
    /// made at 23:30 in São Paulo isn't named after the next day in UTC.
    public static func rowName(for date: Date, timeZone: TimeZone = .autoupdatingCurrent) -> String {
        MomentFormat.string(from: date, format: "YYYY-MM-DD", timeZone: timeZone, locale: Locale(identifier: "en_US_POSIX"))
    }
}

extension BaseFile {
    public func newNote(forView index: Int) -> BaseNewNote {
        var note = BaseNewNote(folder: nil, properties: [])
        var folders: [FolderRule] = []
        var requiredKeys: [String] = []
        let filters = [self.filters, views.indices.contains(index) ? views[index].filters : nil].compactMap(\.self)
        let parts = filters.flatMap(\.requiredExpressions).flatMap { (try? BaseExpression.parse($0))?.requiredParts ?? [] }
        for part in parts {
            if case .call(.member(.identifier("file"), "hasProperty"), let arguments) = part,
               arguments.count == 1, case .literal(.string(let key)) = arguments[0] {
                requiredKeys.append(key)
                continue
            }
            guard let condition = BaseFilterCondition.condition(in: part), let value = condition.value else { continue }
            switch (condition.op, condition.property) {
            case (.inFolder, _), (.equals, "file.folder"):
                // `..` would put the note outside the vault, where the view can't show it.
                if case .text(let folder) = value, !folder.split(separator: "/").contains(where: { $0 == ".." || $0 == "." }) {
                    let folder = folder.split(separator: "/").joined(separator: "/")
                    folders.append(condition.op == .inFolder ? .within(folder) : .exactly(folder))
                }
            case (.equals, let key) where BaseTable.Column(key: key, title: key).isProperty:
                guard !note.properties.contains(where: { $0.key == key }) else { continue }
                note.properties.append(.init(key: key, value: value.propertyValue))
            default:
                continue
            }
        }
        // An equality gives the property a value, so the empty one goes only where none did.
        for key in requiredKeys where !note.properties.contains(where: { $0.key == key }) {
            note.properties.append(.init(key: key, value: .null))
        }
        note.folder = FolderRule.folder(meeting: folders)
        return note
    }
}

/// A folder filter: `file.inFolder(...)`, which takes subfolders too, or `file.folder == ...`, which doesn't.
private enum FolderRule {
    case within(String)
    case exactly(String)

    var folder: String {
        switch self {
        case .within(let folder), .exactly(let folder): folder
        }
    }

    func accepts(_ folder: String) -> Bool {
        let folder = LinkResolver.normalized(folder)
        switch self {
        case .within(let rule): return folder == LinkResolver.normalized(rule) || folder.hasPrefix(LinkResolver.normalized(rule) + "/")
        case .exactly(let rule): return folder == LinkResolver.normalized(rule)
        }
    }

    /// The deepest folder that every rule accepts, so a view that narrows the base's folder to a subfolder gets
    /// its note there. When no folder meets every rule, it falls back to the deepest one named.
    static func folder(meeting rules: [FolderRule]) -> String? {
        let candidates = rules.map(\.folder).sorted { $0.split(separator: "/").count > $1.split(separator: "/").count }
        return candidates.first { folder in rules.allSatisfy { $0.accepts(folder) } } ?? candidates.first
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

private extension BaseExpression {
    /// Each side of `a && b`, all the way down, since a note has to pass both.
    var requiredParts: [BaseExpression] {
        if case .binary("&&", let left, let right) = self { left.requiredParts + right.requiredParts } else { [self] }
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
