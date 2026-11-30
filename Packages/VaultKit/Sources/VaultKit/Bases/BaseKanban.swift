import Foundation

/// A kanban view worked out, as Obsidian 1.14 lays it out: one column per group of the view's `groupBy`, and what
/// dragging a card or a column there can change.
public struct BaseKanban: Sendable {
    public struct Column: Identifiable, Sendable {
        /// `.null` for the files without a value, which Obsidian puts in its None column.
        public let value: BaseValue
        public let rows: [BaseTable.Row]
        public var id: String { BaseQuery.groupKey(value) }
    }

    /// What the view groups by, which decides what a drop can change.
    public enum Grouping: Equatable, Sendable {
        /// The view doesn't group, so the board has no columns.
        case none
        /// A note property, by key: a card dropped in a column takes the column's value.
        case property(String)
        /// `file.folder`: a card dropped in a column moves its file to that folder.
        case folder
        /// A formula or another file field, which no drop can change.
        case readOnly
    }

    public let columns: [Column]
    public let grouping: Grouping

    /// The board for `table`, which the query worked out for `view`. While a search narrows the cards, pass the
    /// table without it as `unsearched`: as in Obsidian, the columns stay where they were, empty or not.
    public init(table: BaseTable, view: BaseFile.View, unsearched: BaseTable? = nil) {
        guard let groupBy = view.groupBy, let groups = table.groups else {
            columns = []
            grouping = .none
            return
        }
        grouping = Self.grouping(of: groupBy.property)
        var columns = groups.map { Column(value: $0.value, rows: $0.rows) }
        // A manual order already lists its columns, even those no card is in, and puts them where it says.
        if view.groupOrder == nil {
            if let all = unsearched?.groups {
                let rowsByID = Dictionary(columns.map { ($0.id, $0.rows) }, uniquingKeysWith: { first, _ in first })
                columns = all.map { Column(value: $0.value, rows: rowsByID[BaseQuery.groupKey($0.value)] ?? []) }
            }
            // Obsidian puts the column of files without a value first, whichever way the groups sort.
            columns = columns.filter(\.value.isEmpty) + columns.filter { !$0.value.isEmpty }
        }
        self.columns = columns
    }

    private init(columns: [Column], grouping: Grouping) {
        self.columns = columns
        self.grouping = grouping
    }

    static func grouping(of property: String) -> Grouping {
        if property == "file.folder" { return .folder }
        return BaseTable.Column(key: property, title: property).isProperty ? .property(property) : .readOnly
    }

    /// Whether cards and columns can be dragged and new notes made in a column. Obsidian allows neither under a
    /// formula or a file field other than the folder.
    public var canEdit: Bool {
        switch grouping {
        case .property, .folder: true
        case .none, .readOnly: false
        }
    }

    /// Whether `row`'s card can go to another column: any file when the view groups by folder, and otherwise a note
    /// whose grouped property the app can write back exactly.
    public func canMove(_ row: BaseTable.Row) -> Bool {
        switch grouping {
        case .folder: true
        case .property(let key): row.item.kind == .note && !row.readOnlyKeys.contains(key)
        case .none, .readOnly: false
        }
    }

    /// The column holding the file at `path`.
    public func column(holding path: String) -> Column? {
        columns.first { $0.rows.contains { $0.item.path == path } }
    }

    /// What a card dropped in `column` writes to the grouped property, read as the property's `type`, since a column
    /// that only `groupOrder` names holds its value as text. A list property gets a list, as Obsidian writes it.
    /// `nil` takes the property out, which is what the column of files without a value means.
    public static func propertyValue(for column: BaseValue, type: PropertyType?) -> BaseValue? {
        guard !column.isEmpty else { return nil }
        var value = column
        if case .string(let text) = column, let type, let typed = try? type.value(from: text) {
            value = typed
        }
        if type == .list || type == .tags, !value.isList {
            value = .list([value])
        }
        return value
    }

    /// The folder a card dropped in `column` moves its file to, by vault path, when the view groups by folder. The
    /// column of files without a value holds the files at the top of the vault, whose folder is empty here, and
    /// Obsidian names that folder `/`.
    public static func folder(for column: BaseValue) -> String? {
        switch column {
        case .null: ""
        case .string(let path): path == "/" ? "" : path
        default: nil
        }
    }

    /// The `groupOrder` that moves the column at `source` to `destination`: every column on the board, in order, with
    /// `.null` for the column of files without a value.
    public func groupOrder(moving source: Int, to destination: Int) -> [BaseValue]? {
        guard source != destination, columns.indices.contains(source), columns.indices.contains(destination) else { return nil }
        var values = columns.map(\.value)
        values.insert(values.remove(at: source), at: destination)
        return values
    }

    /// The `groupOrder` without the column at `index`, which hides it.
    public func groupOrder(hiding index: Int) -> [BaseValue]? {
        guard columns.indices.contains(index) else { return nil }
        var values = columns.map(\.value)
        values.remove(at: index)
        return values
    }

    /// The board with the columns `ids` names in that order, and any others after them as they were. An embed keeps
    /// the order its columns were dragged into this way, since it doesn't write its base.
    public func ordered(by ids: [String]) -> BaseKanban {
        let place = Dictionary(ids.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { first, _ in first })
        let listed = columns.filter { place[$0.id] != nil }.sorted { place[$0.id]! < place[$1.id]! }
        return BaseKanban(columns: listed + columns.filter { place[$0.id] == nil }, grouping: grouping)
    }
}

private extension BaseValue {
    var isList: Bool {
        if case .list = self { true } else { false }
    }
}
