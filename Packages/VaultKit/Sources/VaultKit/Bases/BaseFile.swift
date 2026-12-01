import Foundation

/// A `.base` file: filters that pick notes, formulas that add columns, and views that show them.
/// Follows the syntax in Obsidian's help (Bases › Bases syntax).
public struct BaseFile: Equatable, Sendable {
    public indirect enum Filter: Equatable, Sendable {
        case expression(String)
        case and([Filter])
        case or([Filter])
        /// True when none of its filters are.
        case not([Filter])
    }

    public struct View: Equatable, Sendable {
        public struct Order: Equatable, Sendable {
            /// A column key, like `data` or `formula.mes`.
            public var property: String
            public var ascending: Bool
        }

        public var type: String
        public var name: String
        public var filters: Filter?
        /// Column keys, in order: `file.name`, `autor`, `formula.restantes`.
        public var order: [String]
        public var limit: Int?
        /// Column key to summary name, built in (`Sum`) or defined in the file's `summaries`.
        public var summaries: [String: String]
        /// Sorts rows by the first property, then the next one on ties.
        public var sort: [Order] = []
        /// Splits the rows into one group per value of this property.
        public var groupBy: Order?
        /// The groups to show, in this order, with `.null` for the files that have no value. `nil` shows every
        /// group in `groupBy`'s order, and an empty list hides them all. Each item keeps its YAML type, as Obsidian
        /// reads it, so `"[[Todo]]"` is a link and `1` a number, and a group no file is in yet still knows what to
        /// write. A group matches its rows by text.
        public var groupOrder: [BaseValue]? = nil
        /// Column key to the width a table view gives it, in points, from the `columnSize` Obsidian writes when a
        /// column is resized.
        public var columnSize: [String: Int] = [:]
        /// What the cards, list and kanban layouts read beside the keys above. See `BaseLayouts`.
        public var layout = Layout()
    }

    public var filters: Filter?
    public var formulas: [String: String]
    /// Column key to the name shown in its header.
    public var displayNames: [String: String]
    /// Custom summaries: name to a formula over `values`.
    public var summaries: [String: String]
    public var views: [View]
    /// Parts of the file this app couldn't read, shown above the table instead of being dropped quietly.
    public var problems: [String] = []

    public static func parse(_ yaml: String) throws(BaseError) -> BaseFile {
        let root: [String: Any]
        do {
            guard let loaded = try YAMLLoader.load(yaml) else {
                return BaseFile(filters: nil, formulas: [:], displayNames: [:], summaries: [:], views: [], problems: [])
            }
            guard let dictionary = loaded as? [String: Any] else { throw BaseError.invalidFile("A base file has to be a YAML mapping.") }
            root = dictionary
        } catch let error as BaseError {
            throw error
        } catch {
            throw .invalidFile("This base isn't valid YAML: \(error)")
        }

        let properties = root["properties"] as? [String: Any] ?? [:]
        var displayNames: [String: String] = [:]
        for (key, value) in properties {
            if let name = (value as? [String: Any])?["displayName"] as? String {
                displayNames[columnKey(key)] = name
            }
        }

        var problems: [String] = []
        let views = (root["views"] as? [[String: Any]] ?? []).enumerated().map { index, view in
            View(
                type: view["type"] as? String ?? "table",
                name: view["name"] as? String ?? "View \(index + 1)",
                filters: view["filters"].flatMap { filter($0, problems: &problems) },
                order: (view["order"] as? [Any] ?? []).map { columnKey(String(describing: $0)) },
                limit: view["limit"] as? Int,
                summaries: Dictionary(
                    (view["summaries"] as? [String: Any] ?? [:]).map { (columnKey($0.key), String(describing: $0.value)) },
                    uniquingKeysWith: { first, _ in first }
                ),
                sort: (view["sort"] as? [Any] ?? []).compactMap(order),
                groupBy: view["groupBy"].flatMap(order),
                groupOrder: (view["groupOrder"] as? [Any]).map { $0.map(groupValue) },
                columnSize: columnSizes(view["columnSize"]),
                layout: View.Layout(view)
            )
        }

        let filters = root["filters"].flatMap { filter($0, problems: &problems) }
        return BaseFile(
            filters: filters,
            formulas: (root["formulas"] as? [String: Any] ?? [:]).mapValues { String(describing: $0) },
            displayNames: displayNames,
            summaries: (root["summaries"] as? [String: Any] ?? [:]).mapValues { String(describing: $0) },
            views: views,
            problems: problems
        )
    }

    /// A ```base block in a note. Obsidian's editor indents with tabs, which YAML doesn't allow, so each tab that
    /// starts a line reads as four spaces first, as Obsidian reads the block.
    public static func parse(codeBlock code: String) throws(BaseError) -> BaseFile {
        try parse(yaml(ofCodeBlock: code))
    }

    /// A ```base block's code as YAML, with each tab that starts a line as four spaces. Changes to the block start
    /// from this text, as in Obsidian, which writes the block back with spaces.
    public static func yaml(ofCodeBlock code: String) -> String {
        let indents = /^\t+/.anchorsMatchLineEndings()
        return code.replacing(indents) { String(repeating: " ", count: 4 * $0.output.count) }
    }

    /// `note.autor` and `autor` name the same column.
    /// `{property: data, direction: DESC}`, as `sort` items and `groupBy` are written.
    private static func order(_ value: Any) -> View.Order? {
        guard let dictionary = value as? [String: Any], let property = dictionary["property"] else { return nil }
        let direction = (dictionary["direction"] as? String)?.uppercased()
        return View.Order(property: columnKey(String(describing: property)), ascending: direction != "DESC")
    }

    /// `columnSize` as Obsidian reads it: a width above zero for each column, by key. Obsidian looks a column up by
    /// its full id, like `note.area`, so a bare `area` counts for nothing, and neither does anything else.
    private static func columnSizes(_ value: Any?) -> [String: Int] {
        var sizes: [String: Int] = [:]
        for (key, width) in value as? [String: Any] ?? [:] where columnSizeKey(for: columnKey(key)) == key {
            let width = (width as? Int) ?? (width as? Double).flatMap { $0.isFinite ? Int($0.rounded()) : nil }
            if let width, width > 0 { sizes[columnKey(key)] = width }
        }
        return sizes
    }

    /// The key `columnSize` gives a column: its full id, as `note.area`, `file.name` or `formula.total`.
    static func columnSizeKey(for column: String) -> String {
        column.hasPrefix("file.") || column.hasPrefix("formula.") ? column : "note." + column
    }

    /// A `groupOrder` item as the value of the group it names. `null` names the files without a value.
    private static func groupValue(_ value: Any) -> BaseValue {
        let value = BaseValue(yaml: value)
        return value.isEmpty ? .null : value
    }

    public static func columnKey(_ key: String) -> String {
        key.hasPrefix("note.") ? String(key.dropFirst(5)) : key
    }

    private static func filter(_ value: Any, problems: inout [String]) -> Filter? {
        if let string = value as? String {
            return .expression(string)
        }
        guard let object = value as? [String: Any], object.count == 1, let (key, list) = object.first,
              let items = list as? [Any], ["and", "or", "not"].contains(key) else {
            problems.append("A filter isn't in a shape this app reads: \(value)")
            return nil
        }
        let filters = items.compactMap { filter($0, problems: &problems) }
        switch key {
        case "and": return .and(filters)
        case "or": return .or(filters)
        default: return .not(filters)
        }
    }

    /// The base as Obsidian shows it. One without views, like the empty file Obsidian makes for a new base, shows a
    /// table named View.
    public func withDefaultView() -> BaseFile {
        guard views.isEmpty else { return self }
        var base = self
        base.views = [View(type: Self.defaultView.type, name: Self.defaultView.name, filters: nil, order: [], limit: nil, summaries: [:])]
        return base
    }

    /// The view a base without views shows as.
    static let defaultView = (type: "table", name: "View")

    /// The view `![[Base.base#Name]]` asks for, by its exact `name`, as Obsidian finds it. `nil` when no view has the
    /// name.
    public func viewIndex(named name: String) -> Int? {
        views.firstIndex { $0.name == name }
    }

    /// Where the view shown at `index` under `name` is after the base is read again: still at `index` when the view
    /// there has that name, so two views with the same name stay apart, or else the first view with the name.
    public func viewIndex(following name: String, at index: Int) -> Int? {
        views.indices.contains(index) && views[index].name == name ? index : viewIndex(named: name)
    }

    /// The header for a column: its display name, Obsidian's label for a file property, or the key without its
    /// `formula.` or `file.` prefix.
    public func title(for key: String) -> String {
        if let name = displayNames[key] { return name }
        if key == "file.name" { return "Name" }
        if let label = Self.fileLabels[key] { return label }
        for prefix in ["formula.", "file."] where key.hasPrefix(prefix) {
            return String(key.dropFirst(prefix.count))
        }
        return key
    }

    /// The labels Obsidian gives file properties without a display name, in lowercase as it writes them (its
    /// `labelFileProp…` strings, as of 1.15).
    static let fileLabels = [
        "file.file": "file",
        "file.basename": "file base name",
        "file.fullname": "file full name",
        "file.path": "file path",
        "file.folder": "folder",
        "file.ext": "file extension",
        "file.ctime": "created time",
        "file.mtime": "modified time",
        "file.size": "file size",
        "file.links": "file links",
        "file.backlinks": "file backlinks",
        "file.embeds": "file embeds",
        "file.tags": "file tags",
    ]
}

extension BaseFile.View {
    /// The narrowest Obsidian draws a column, whatever `columnSize` says: its `--bases-table-column-min-width`.
    public static let minimumColumnWidth = 40

    /// The width the view gives column `key`, as Obsidian draws it, or `nil` for the table's own.
    public func columnWidth(of key: String) -> Int? {
        columnSize[key].map { max($0, Self.minimumColumnWidth) }
    }
}
