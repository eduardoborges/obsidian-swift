import Foundation
import Yams

/// The changes the base's toolbar makes: views, sorting, grouping, columns and the row limit. Each one goes
/// through the line writer, so the rest of the file stays as it was.
extension BaseFileWriter {
    // MARK: Views

    /// Adds a view at the end, as Obsidian's Add view does.
    public static func addingView(type: String, name: String, to original: String) throws(BaseError) -> String {
        try write(original) { _ throws(BaseError) in
            InsertItemChange(path: ["views"], index: nil, value: .mapping([("type", .text(type)), ("name", .text(name))]))
        }.text
    }

    /// Writes the table view that a base without views shows as (see `BaseFile.withDefaultView()`), so a change to
    /// that view has somewhere to go. Obsidian writes it with the first change too. A base with views stays as it is.
    public static func addingDefaultView(to original: String) throws(BaseError) -> String {
        guard try BaseFile.parse(original).views.isEmpty else { return original }
        return try addingView(type: BaseFile.defaultView.type, name: BaseFile.defaultView.name, to: original)
    }

    /// Puts a copy of view `index` right after it, with all its settings, named `name`.
    public static func duplicatingView(_ index: Int, as name: String, in original: String) throws(BaseError) -> String {
        try write(original) { root throws(BaseError) in
            _ = try root.view(index)
            return try DuplicateViewChange(index, named: name)
        }.text
    }

    public static func renamingView(_ index: Int, to name: String, in original: String) throws(BaseError) -> String {
        try settingViewKey("name", of: index, to: .text(name), in: original)
    }

    /// Shows view `index` as a table, cards, a list or a kanban board. Its other settings stay.
    public static func settingType(_ type: String, ofView index: Int, in original: String) throws(BaseError) -> String {
        try settingViewKey("type", of: index, to: .text(type), in: original)
    }

    public static func removingView(_ index: Int, from original: String) throws(BaseError) -> String {
        try write(original) { root throws(BaseError) in
            _ = try root.view(index)
            return RemoveItemChange(path: ["views"], index: index, whenEmpty: .keepEmptyList)
        }.text
    }

    /// Moves view `source` to `destination`, its place among the views once moved. The first view is the one
    /// a base opens on.
    public static func movingView(_ source: Int, to destination: Int, in original: String) throws(BaseError) -> String {
        try write(original) { root throws(BaseError) in
            _ = try root.view(source)
            _ = try root.view(destination)
            return MoveItemChange(path: ["views"], source: source, destination: destination)
        }.text
    }

    // MARK: Sort

    /// Sorts view `index` by `property` after the properties it already sorts by.
    public static func addingSort(_ property: String, ascending: Bool, toView index: Int, of original: String) throws(BaseError) -> String {
        try write(original) { root throws(BaseError) in
            _ = try root.view(index)
            return InsertItemChange(path: ["views", .index(index), "sort"], index: nil, value: sortItem(property, ascending: ascending))
        }.text
    }

    /// Sets the direction of the view's sort item at `position`. A position counts the sort items `BaseFile`
    /// reads, as the Sort popover lists them, so an item without a property doesn't shift the rest.
    public static func settingSortDirection(ascending: Bool, at position: Int, inView index: Int, of original: String) throws(BaseError) -> String {
        try write(original) { root throws(BaseError) in
            let item = try sortIndex(position, inView: index, in: root)
            return SetChange(["views", .index(index), "sort", .index(item), "direction"], to: direction(ascending), in: root)
        }.text
    }

    /// Sorts by another property at `position`, keeping its direction.
    public static func settingSortProperty(_ property: String, at position: Int, inView index: Int, of original: String) throws(BaseError) -> String {
        try write(original) { root throws(BaseError) in
            let item = try sortIndex(position, inView: index, in: root)
            return SetChange(["views", .index(index), "sort", .index(item), "property"], to: .text(property), in: root)
        }.text
    }

    /// Stops sorting by the property at `position`. The last one takes `sort` along.
    public static func removingSort(at position: Int, inView index: Int, of original: String) throws(BaseError) -> String {
        try write(original) { root throws(BaseError) in
            let item = try sortIndex(position, inView: index, in: root)
            return RemoveItemChange(path: ["views", .index(index), "sort"], index: item, whenEmpty: .removeKey)
        }.text
    }

    /// Moves a sort property to `destination`, which sets which one decides first.
    public static func movingSort(from source: Int, to destination: Int, inView index: Int, of original: String) throws(BaseError) -> String {
        try write(original) { root throws(BaseError) in
            let from = try sortIndex(source, inView: index, in: root)
            let to = try sortIndex(destination, inView: index, in: root)
            return MoveItemChange(path: ["views", .index(index), "sort"], source: from, destination: to)
        }.text
    }

    // MARK: Groups

    /// Groups view `index` by `property` in `ascending` order, or stops grouping it for `nil`. Another property
    /// drops the view's `groupOrder`, which lists values of the old one, and so does stopping.
    public static func settingGroupBy(_ property: String?, ascending: Bool = true, inView index: Int, of original: String) throws(BaseError) -> String {
        let view = try viewSettings(index, of: original)
        let groupBy: YAMLPath = ["views", .index(index), "groupBy"]
        guard let property else {
            var text = try write(original) { _ throws(BaseError) in RemoveKeyChange(path: groupBy) }.text
            text = try write(text) { _ throws(BaseError) in RemoveKeyChange(path: ["views", .index(index), "groupOrder"]) }.text
            return text
        }
        var text = original
        if view.groupBy.map({ BaseFile.columnKey($0.property) }) != BaseFile.columnKey(property) {
            text = try write(text) { root throws(BaseError) in SetChange(groupBy + ["property"], to: .text(property), in: root) }.text
            text = try write(text) { _ throws(BaseError) in RemoveKeyChange(path: ["views", .index(index), "groupOrder"]) }.text
        }
        return try write(text) { root throws(BaseError) in SetChange(groupBy + ["direction"], to: direction(ascending), in: root) }.text
    }

    /// Sets the groups the view shows, in order, or lets `groupBy` order every group again for `nil`. `.null`
    /// stands for the files with no value.
    public static func settingGroupOrder(_ values: [BaseValue]?, inView index: Int, of original: String) throws(BaseError) -> String {
        _ = try viewSettings(index, of: original)
        let path: YAMLPath = ["views", .index(index), "groupOrder"]
        guard let values else {
            return try write(original) { _ throws(BaseError) in RemoveKeyChange(path: path) }.text
        }
        return try write(original) { root throws(BaseError) in SetChange(path, to: .sequence(.init(values.map(groupNode))), in: root) }.text
    }

    /// Shows the group of `value` after the ones the view's `groupOrder` lists.
    public static func addingGroup(_ value: BaseValue, inView index: Int, of original: String) throws(BaseError) -> String {
        _ = try viewSettings(index, of: original)
        return try write(original) { _ throws(BaseError) in
            InsertItemChange(path: ["views", .index(index), "groupOrder"], index: nil, value: groupNode(value))
        }.text
    }

    /// Hides the group at `position` in the view's `groupOrder`. Hiding the last one leaves an empty list,
    /// which hides every group.
    public static func removingGroup(at position: Int, inView index: Int, of original: String) throws(BaseError) -> String {
        let view = try viewSettings(index, of: original)
        guard let order = view.groupOrder, order.indices.contains(position) else {
            throw .invalidFile("The view lists no group \(position + 1).")
        }
        return try write(original) { _ throws(BaseError) in
            RemoveItemChange(path: ["views", .index(index), "groupOrder"], index: position, whenEmpty: .keepEmptyList)
        }.text
    }

    public static func movingGroup(from source: Int, to destination: Int, inView index: Int, of original: String) throws(BaseError) -> String {
        let view = try viewSettings(index, of: original)
        guard let order = view.groupOrder, order.indices.contains(source), order.indices.contains(destination) else {
            throw .invalidFile("The view lists no group \(source + 1).")
        }
        return try write(original) { _ throws(BaseError) in
            MoveItemChange(path: ["views", .index(index), "groupOrder"], source: source, destination: destination)
        }.text
    }

    // MARK: Columns

    /// Hides a column. The last one takes `order` along, and the view shows only the name column.
    public static func removingColumn(_ key: String, fromView index: Int, of original: String) throws(BaseError) -> String {
        try write(original) { root throws(BaseError) in
            let order = try root.view(index)["order"]?.sequence ?? []
            guard let position = order.firstIndex(where: { $0.string.map(BaseFile.columnKey) == BaseFile.columnKey(key) }) else {
                throw .invalidFile("The view doesn't show \(key).")
            }
            return RemoveItemChange(path: ["views", .index(index), "order"], index: position, whenEmpty: .removeKey)
        }.text
    }

    /// Moves the column at `source` in the view's `order` to `destination`.
    public static func movingColumn(from source: Int, to destination: Int, inView index: Int, of original: String) throws(BaseError) -> String {
        try write(original) { root throws(BaseError) in
            let order = try root.view(index)["order"]?.sequence ?? []
            guard order.indices.contains(source), order.indices.contains(destination) else {
                throw .invalidFile("The view has no column \(source + 1).")
            }
            return MoveItemChange(path: ["views", .index(index), "order"], source: source, destination: destination)
        }.text
    }

    // MARK: Limit

    /// Shows at most `limit` rows in view `index`, or every row for `nil`.
    public static func settingLimit(_ limit: Int?, inView index: Int, of original: String) throws(BaseError) -> String {
        guard let limit else {
            _ = try viewSettings(index, of: original)
            return try write(original) { _ throws(BaseError) in RemoveKeyChange(path: ["views", .index(index), "limit"]) }.text
        }
        guard limit > 0 else { throw .invalidFile("The limit has to be a whole number above 0.") }
        return try settingViewKey("limit", of: index, to: .integer(limit), in: original)
    }

    // MARK: Helpers

    private static func settingViewKey(_ key: String, of index: Int, to value: Node, in original: String) throws(BaseError) -> String {
        try write(original) { root throws(BaseError) in
            _ = try root.view(index)
            return SetChange(["views", .index(index), .key(key)], to: value, in: root)
        }.text
    }

    private static func viewSettings(_ index: Int, of original: String) throws(BaseError) -> BaseFile.View {
        let base = try BaseFile.parse(original)
        guard base.views.indices.contains(index) else { throw .invalidFile("This base has no view \(index + 1) to change.") }
        return base.views[index]
    }

    private static func sortItem(_ property: String, ascending: Bool) -> Node {
        .mapping([("property", .text(property)), ("direction", direction(ascending))])
    }

    /// Where the sort item at `position` is in the view's `sort` list, counting only the items with a
    /// `property`, which are the ones `BaseFile` reads.
    private static func sortIndex(_ position: Int, inView index: Int, in root: Node.Mapping) throws(BaseError) -> Int {
        let sort = try root.view(index)["sort"]?.sequence ?? []
        let readable = sort.indices.filter { sort[$0].mapping?["property"] != nil }
        guard readable.indices.contains(position) else { throw .invalidFile("The view has no sort property \(position + 1).") }
        return readable[position]
    }

    /// `ASC` and `DESC`, as Obsidian writes them.
    private static func direction(_ ascending: Bool) -> Node {
        .text(ascending ? "ASC" : "DESC")
    }

    /// A group's value as `groupOrder` lists it. Numbers and booleans go in as they are, and a link as
    /// `[[target]]`, as Obsidian writes them, so they read back as the same group with the same type.
    private static func groupNode(_ value: BaseValue) -> Node {
        switch value {
        case .null: .nullValue
        case .bool(let bool): .boolean(bool)
        case .link(let link): .text(link.wikiText)
        case .number(let number) where number == number.rounded() && abs(number) < 1e15: .integer(Int(number))
        case .number(let number): .scalar(.init(BaseValue.plain(number), Tag(.float)))
        default: value.isEmpty ? .nullValue : .text(value.text)
        }
    }
}
