import Foundation
import Yams

/// Changes a base's settings in place. Only the lines that change are touched, so comments, quoting, key
/// order, blank lines and CRLF line breaks stay as they were, and Obsidian reads the rest of the file as before.
///
/// Each change is made twice: on the tree Yams reads, which says what the file has to mean afterwards, and as
/// edits to the file's lines (see `YAMLLines`). The edited text is read back and has to mean exactly that
/// tree. When it doesn't, or the change lands where line edits aren't safe (inside a flow mapping, on an
/// anchor or alias, on a value that runs over several lines, in a layout `YAMLLines` doesn't follow),
/// `BaseFileRewrite` writes the whole file again from the tree, and its comments are lost.
public enum BaseFileWriter {
    /// Sets the summary under one column of a view, or removes it when `name` is `nil`.
    public static func settingSummary(_ name: String?, forColumn key: String, inView index: Int, of original: String) throws(BaseError) -> String {
        try write(original) { root throws(BaseError) in try SummaryChange(name, column: key, view: index, in: root) }.text
    }

    /// Sets a formula's expression, and adds the formula under `formulas` when the base doesn't have it yet.
    public static func settingFormula(_ name: String, to expression: String, in original: String) throws(BaseError) -> String {
        try write(original) { root throws(BaseError) in try FormulaChange(name, expression: expression, in: root) }.text
    }

    /// Adds a column at the end of a view's `order`. A view without an `order` shows only the name column,
    /// so its new `order` starts with `file.name` and the name column stays.
    public static func addingColumn(_ key: String, toView index: Int, of original: String) throws(BaseError) -> String {
        try write(original) { root throws(BaseError) in try ColumnChange(key, view: index, in: root) }.text
    }

    /// Removes a formula and every setting that names its column: its display name and its place in each
    /// view's order, summaries, sort and groupBy. Filters and other formulas that use it stay as written.
    public static func removingFormula(_ name: String, from original: String) throws(BaseError) -> String {
        try write(original) { root throws(BaseError) in RemoveFormulaChange(name, in: root) }.text
    }

    /// Sets the name a column's header shows, or removes it when `displayName` is `nil`. `key` is the
    /// column's key, like `autor` or `formula.restantes`.
    public static func settingDisplayName(_ displayName: String?, forColumn key: String, in original: String) throws(BaseError) -> String {
        try write(original) { root throws(BaseError) in try DisplayNameChange(displayName, column: key, in: root) }.text
    }

    /// The changed text, and whether it had to be written again from the tree.
    struct Written {
        let text: String
        let rewritten: Bool
    }

    static func write<Change: BaseChange>(_ original: String, _ makeChange: (Node.Mapping) throws(BaseError) -> Change) throws(BaseError) -> Written {
        let before = try tree(of: original)
        let change = try makeChange(before)
        var after = before
        try change.apply(to: &after)
        // A change to what's already there keeps the exact bytes, so the caller can skip saving.
        if sameMeaning(.mapping(after), .mapping(before)) {
            return Written(text: original, rewritten: false)
        }

        if let lines = try? YAMLLines(original),
           let text = try? lines.applying(change.edits(in: lines)),
           let reread = try? tree(of: text), sameMeaning(.mapping(reread), .mapping(after)) {
            return Written(text: text, rewritten: false)
        }
        let text = try BaseFileRewrite.text(of: after, crlf: original.contains("\r\n"))
        guard let reread = try? tree(of: text), sameMeaning(.mapping(reread), .mapping(after)) else {
            throw .invalidFile("Couldn't write the base without changing its other settings.")
        }
        return Written(text: text, rewritten: true)
    }

    static func tree(of yaml: String) throws(BaseError) -> Node.Mapping {
        let node: Node?
        do {
            node = try Yams.compose(yaml: yaml)
        } catch {
            throw .invalidFile("This base isn't valid YAML: \(error)")
        }
        guard let node else { return [:] }
        guard case .mapping(let root) = node else { throw .invalidFile("A base file has to be a YAML mapping.") }
        return root
    }

    /// Scalars that read as the same typed value, lists with the same items in order, and mappings with
    /// the same keys and values in any order, since a new key can go in anywhere.
    static func sameMeaning(_ lhs: Node, _ rhs: Node) -> Bool {
        switch (lhs, rhs) {
        case (.scalar(let lhs), .scalar(let rhs)):
            return lhs == rhs
        case (.sequence(let lhs), .sequence(let rhs)):
            return lhs.count == rhs.count && zip(lhs, rhs).allSatisfy { sameMeaning($0, $1) }
        case (.mapping(let lhs), .mapping(let rhs)):
            guard lhs.count == rhs.count else { return false }
            // Found by key, so a base with hundreds of formulas isn't compared in quadratic time. Yams
            // refuses duplicate keys, so keeping the first one is only a guard.
            let values = Dictionary(rhs.map { ($0.key, $0.value) }, uniquingKeysWith: { first, _ in first })
            return lhs.allSatisfy { pair in values[pair.key].map { sameMeaning($0, pair.value) } ?? false }
        default:
            return false
        }
    }
}

/// One change to a base, made on the tree Yams reads and again as edits to the file's lines.
protocol BaseChange {
    func apply(to root: inout Node.Mapping) throws(BaseError)
    func edits(in yaml: YAMLLines) throws(YAMLLines.Unsupported) -> [YAMLLines.Edit]
}

// MARK: - Summaries

/// Sets or removes the summary under one column of a view.
struct SummaryChange: BaseChange {
    let view: Int
    /// The column as the file names it: by an existing summary's key, or as the view's `order` spells it.
    let key: ScalarText
    let name: ScalarText?

    init(_ name: String?, column: String, view: Int, in root: Node.Mapping) throws(BaseError) {
        let mapping = try root.view(view)
        let summaries = mapping["summaries"]?.mapping ?? [:]
        let order = mapping["order"]?.sequence.map(Array.init) ?? []
        let column = BaseFile.columnKey(column)
        let existing = summaries.keys.first { $0.string.map(BaseFile.columnKey) == column }
        let spelled = existing?.string ?? order.lazy.compactMap(\.string).first { BaseFile.columnKey($0) == column } ?? column

        self.view = view
        key = try ScalarText(spelled, as: .key)
        if let name {
            self.name = try ScalarText(name, as: .value, replacing: existing.flatMap { summaries[$0] })
        } else {
            self.name = nil
        }
    }

    func apply(to root: inout Node.Mapping) throws(BaseError) {
        try root.updateView(view) { view in
            var summaries = view["summaries"]?.mapping ?? [:]
            let existing = summaries.existingKey(key.string)
            guard name != nil || existing != nil else { return }
            if let existing, let name, summaries[existing]?.readsInBase(as: name.requested) == true { return }
            summaries[existing ?? key.node] = name?.node
            view["summaries"] = summaries.isEmpty ? nil : .mapping(summaries)
        }
    }

    func edits(in yaml: YAMLLines) throws(YAMLLines.Unsupported) -> [YAMLLines.Edit] {
        let view = try yaml.view(self.view)
        guard let summaries = view["summaries"] else {
            guard let name else { return [] }
            let lines = [
                yaml.entryLine("summaries", column: view.column),
                yaml.entryLine(key.text, name.text, column: view.column + yaml.indentUnit),
            ]
            return [yaml.inserting(lines, key: "summaries", into: view, order: YAMLLines.viewKeys)]
        }

        switch summaries.value {
        case .mapping(let mapping):
            if let entry = mapping[key.string] {
                guard let name else {
                    return [try yaml.removing(mapping.entries.count == 1 ? summaries : entry)]
                }
                return [try yaml.replacingValue(of: entry, with: name.text)]
            }
            guard let name else { return [] }
            return [yaml.inserting([yaml.entryLine(key.text, name.text, column: mapping.column)], after: mapping.lastLine)]
        case .empty, .inline, .sequence:
            guard let name else { return [] }
            let line = yaml.entryLine(key.text, name.text, column: summaries.column + yaml.indentUnit)
            guard let edits = yaml.filling(summaries, with: [line]) else {
                throw YAMLLines.Unsupported(reason: "The view's summaries aren't a block mapping.")
            }
            return edits
        }
    }
}

// MARK: - Formulas

/// Sets a formula's expression under the top-level `formulas`, adding the formula when it's new. With `section`
/// set to `summaries`, it does the same for a custom summary, whose formula works on `values`.
struct FormulaChange: BaseChange {
    let section: String
    let name: ScalarText
    let expression: ScalarText

    init(_ name: String, expression: String, section: String = "formulas", in root: Node.Mapping) throws(BaseError) {
        let formulas = root[section]?.mapping ?? [:]
        self.section = section
        self.name = try ScalarText(name, as: .key)
        let existing = formulas.existingKey(self.name.string).flatMap { formulas[$0] }
        // A new expression goes in single quotes like the examples in Obsidian's help, so none of its
        // characters can read as YAML. One being replaced keeps its own style when it can.
        self.expression = try ScalarText(expression, as: .value, order: [.singleQuoted], replacing: existing)
    }

    func apply(to root: inout Node.Mapping) throws(BaseError) {
        var formulas = root[section]?.mapping ?? [:]
        let existing = formulas.existingKey(name.string)
        if let existing, formulas[existing]?.readsInBase(as: expression.requested) == true { return }
        formulas[existing ?? name.node] = expression.node
        root[section] = .mapping(formulas)
    }

    func edits(in yaml: YAMLLines) throws(YAMLLines.Unsupported) -> [YAMLLines.Edit] {
        func line(_ column: Int) -> String { yaml.entryLine(name.text, expression.text, column: column) }
        guard let formulas = yaml.root[section] else {
            let lines = [yaml.entryLine(section, column: yaml.root.column), line(yaml.root.column + yaml.indentUnit)]
            return [yaml.inserting(lines, key: section, into: yaml.root, order: YAMLLines.baseKeys)]
        }
        switch formulas.value {
        case .mapping(let mapping):
            if let entry = mapping[name.string] {
                return [try yaml.replacingValue(of: entry, with: expression.text)]
            }
            return [yaml.inserting([line(mapping.column)], after: mapping.lastLine)]
        case .empty, .inline, .sequence:
            guard let edits = yaml.filling(formulas, with: [line(formulas.column + yaml.indentUnit)]) else {
                throw YAMLLines.Unsupported(reason: "The base's \(section) aren't a block mapping.")
            }
            return edits
        }
    }
}

// MARK: - Columns

/// Adds a column at the end of a view's `order`, starting the `order` with `file.name` when it's new.
struct ColumnChange: BaseChange {
    let view: Int
    /// The keys to add as block items, `- key`, and as items of a flow list like `[a, b]`.
    let items: [ScalarText]
    let flowItems: [ScalarText]

    init(_ column: String, view: Int, in root: Node.Mapping) throws(BaseError) {
        let order = try root.view(view)["order"]?.sequence ?? []
        let keys: [String] = if order.contains(where: { $0.string.map(BaseFile.columnKey) == BaseFile.columnKey(column) }) {
            []
        } else if order.isEmpty, column != "file.name" {
            ["file.name", column]
        } else {
            [column]
        }
        self.view = view
        var items: [ScalarText] = []
        var flowItems: [ScalarText] = []
        for key in keys {
            items.append(try ScalarText(key, as: .value))
            flowItems.append(try ScalarText(key, as: .flowItem))
        }
        self.items = items
        self.flowItems = flowItems
    }

    func apply(to root: inout Node.Mapping) throws(BaseError) {
        guard !items.isEmpty else { return }
        try root.updateView(view) { view in
            var order = view["order"]?.sequence ?? []
            order.append(contentsOf: items.map(\.node))
            view["order"] = .sequence(order)
        }
    }

    func edits(in yaml: YAMLLines) throws(YAMLLines.Unsupported) -> [YAMLLines.Edit] {
        let view = try yaml.view(self.view)
        func lines(dashesAt column: Int) -> [String] { items.map { yaml.itemLine($0.text, column: column) } }
        guard let order = view["order"] else {
            let newLines = [yaml.entryLine("order", column: view.column)] + lines(dashesAt: view.column + yaml.listIndent)
            return [yaml.inserting(newLines, key: "order", into: view, order: YAMLLines.viewKeys)]
        }
        switch order.value {
        case .sequence(let sequence):
            return [yaml.inserting(lines(dashesAt: sequence.column), after: sequence.lastLine)]
        case .inline(let list) where list.kind == .flowSequence:
            return [try yaml.appending(flowItems.map(\.text), toFlowList: list)]
        case .empty, .inline, .mapping:
            guard let edits = yaml.filling(order, with: lines(dashesAt: order.column + yaml.listIndent)) else {
                throw YAMLLines.Unsupported(reason: "The view's order isn't a list.")
            }
            return edits
        }
    }
}

/// Removes a formula from `formulas` and its column from `properties` and from every view.
struct RemoveFormulaChange: BaseChange {
    /// What one view loses. Lists are matched by position, so the lines must hold as many items as the tree.
    struct ViewPlan {
        var order: [Int] = []
        var orderCount = 0
        var summaries: [String] = []
        var sort: [Int] = []
        var sortCount = 0
        var groupBy = false

        var isEmpty: Bool { order.isEmpty && summaries.isEmpty && sort.isEmpty && !groupBy }
    }

    /// The formula's key in `formulas`, when the base has it.
    let formula: String?
    /// The keys in `properties` that name its column.
    let properties: [String]
    let views: [(index: Int, plan: ViewPlan)]

    init(_ name: String, in root: Node.Mapping) {
        let column = "formula." + name
        func namesColumn(_ node: Node?) -> Bool { node?.string.map(BaseFile.columnKey) == column }

        formula = root["formulas"]?.mapping?.existingKey(name)?.string
        properties = root["properties"]?.mapping?.keys.filter(namesColumn).compactMap(\.string) ?? []
        var views: [(Int, ViewPlan)] = []
        for (index, node) in (root["views"]?.sequence ?? []).enumerated() {
            guard case .mapping(let view) = node else { continue }
            var plan = ViewPlan()
            if let order = view["order"]?.sequence {
                plan.order = order.indices.filter { namesColumn(order[$0]) }
                plan.orderCount = order.count
            }
            plan.summaries = view["summaries"]?.mapping?.keys.filter(namesColumn).compactMap(\.string) ?? []
            if let sort = view["sort"]?.sequence {
                plan.sort = sort.indices.filter { namesColumn(sort[$0].mapping?["property"]) }
                plan.sortCount = sort.count
            }
            plan.groupBy = namesColumn(view["groupBy"]?.mapping?["property"])
            if !plan.isEmpty { views.append((index, plan)) }
        }
        self.views = views
    }

    func apply(to root: inout Node.Mapping) throws(BaseError) {
        if let formula, let formulas = root["formulas"]?.mapping {
            root["formulas"] = Self.removing([formula], from: formulas)
        }
        if !properties.isEmpty, let mapping = root["properties"]?.mapping {
            root["properties"] = Self.removing(properties, from: mapping)
        }
        for (index, plan) in views {
            try root.updateView(index) { view in
                if let order = view["order"]?.sequence, !plan.order.isEmpty {
                    view["order"] = Self.removing(plan.order, from: order)
                }
                if let summaries = view["summaries"]?.mapping, !plan.summaries.isEmpty {
                    view["summaries"] = Self.removing(plan.summaries, from: summaries)
                }
                if let sort = view["sort"]?.sequence, !plan.sort.isEmpty {
                    view["sort"] = Self.removing(plan.sort, from: sort)
                }
                if plan.groupBy {
                    view["groupBy"] = nil
                }
            }
        }
    }

    /// The mapping without those keys, or `nil` when nothing is left, so its key goes too.
    private static func removing(_ keys: [String], from mapping: Node.Mapping) -> Node? {
        var mapping = mapping
        for key in keys {
            if let node = mapping.existingKey(key) { mapping[node] = nil }
        }
        return mapping.isEmpty ? nil : .mapping(mapping)
    }

    private static func removing(_ indexes: [Int], from sequence: Node.Sequence) -> Node? {
        var sequence = sequence
        for index in indexes.sorted().reversed() { sequence.remove(at: index) }
        return sequence.isEmpty ? nil : .sequence(sequence)
    }

    func edits(in yaml: YAMLLines) throws(YAMLLines.Unsupported) -> [YAMLLines.Edit] {
        var edits: [YAMLLines.Edit] = []
        if let formula {
            edits += try yaml.removing([formula], from: yaml.root.entry("formulas"))
        }
        if !properties.isEmpty {
            edits += try yaml.removing(properties, from: yaml.root.entry("properties"))
        }
        for (index, plan) in views {
            let view = try yaml.view(index)
            if !plan.order.isEmpty {
                edits += try yaml.removing(items: plan.order, of: plan.orderCount, from: view.entry("order"))
            }
            if !plan.summaries.isEmpty {
                edits += try yaml.removing(plan.summaries, from: view.entry("summaries"))
            }
            if !plan.sort.isEmpty {
                edits += try yaml.removing(items: plan.sort, of: plan.sortCount, from: view.entry("sort"))
            }
            if plan.groupBy {
                edits.append(try yaml.removing(view.entry("groupBy")))
            }
        }
        return edits
    }
}

// MARK: - Display names

/// Sets or removes `properties.<column>.displayName`, the name a column's header shows.
struct DisplayNameChange: BaseChange {
    /// The column as `properties` names it, where `note.data` and `data` are the same column.
    let key: ScalarText
    let displayName: ScalarText?

    init(_ displayName: String?, column: String, in root: Node.Mapping) throws(BaseError) {
        let properties = root["properties"]?.mapping ?? [:]
        let existing = properties.keys.first { $0.string.map(BaseFile.columnKey) == BaseFile.columnKey(column) }
        key = try ScalarText(existing?.string ?? column, as: .key)
        if let displayName {
            let current = existing.flatMap { properties[$0]?.mapping?["displayName"] }
            self.displayName = try ScalarText(displayName, as: .value, replacing: current)
        } else {
            self.displayName = nil
        }
    }

    func apply(to root: inout Node.Mapping) throws(BaseError) {
        var properties = root["properties"]?.mapping ?? [:]
        let keyNode = properties.existingKey(key.string)
        var settings = keyNode.flatMap { properties[$0]?.mapping } ?? [:]
        let nameKey = settings.existingKey("displayName")
        guard displayName != nil || nameKey != nil else { return }
        if let nameKey, let displayName, settings[nameKey] == .scalar(.init(displayName.requested, Tag(.str))) { return }
        settings[nameKey ?? .scalar(.init("displayName", Tag(.str)))] = displayName?.node
        properties[keyNode ?? key.node] = settings.isEmpty ? nil : .mapping(settings)
        root["properties"] = properties.isEmpty ? nil : .mapping(properties)
    }

    func edits(in yaml: YAMLLines) throws(YAMLLines.Unsupported) -> [YAMLLines.Edit] {
        let unit = yaml.indentUnit
        func lines(at column: Int, _ displayName: ScalarText) -> [String] {
            [yaml.entryLine(key.text, column: column), yaml.entryLine("displayName", displayName.text, column: column + unit)]
        }
        guard let properties = yaml.root["properties"] else {
            guard let displayName else { return [] }
            let column = yaml.root.column
            let newLines = [yaml.entryLine("properties", column: column)] + lines(at: column + unit, displayName)
            return [yaml.inserting(newLines, key: "properties", into: yaml.root, order: YAMLLines.baseKeys)]
        }

        let mapping: YAMLLines.Mapping
        switch properties.value {
        case .mapping(let found):
            mapping = found
        case .empty, .inline, .sequence:
            guard let displayName else { return [] }
            guard let edits = yaml.filling(properties, with: lines(at: properties.column + unit, displayName)) else {
                throw YAMLLines.Unsupported(reason: "The base's properties aren't a block mapping.")
            }
            return edits
        }
        guard let entry = mapping[key.string] else {
            guard let displayName else { return [] }
            return [yaml.inserting(lines(at: mapping.column, displayName), after: mapping.lastLine)]
        }

        switch entry.value {
        case .mapping(let settings):
            guard let name = settings["displayName"] else {
                guard let displayName else { return [] }
                return [yaml.inserting([yaml.entryLine("displayName", displayName.text, column: settings.column)], after: settings.lastLine)]
            }
            if let displayName {
                return [try yaml.replacingValue(of: name, with: displayName.text)]
            }
            // The column's last setting takes its key along, and the last column takes `properties`.
            if settings.entries.count > 1 { return [try yaml.removing(name)] }
            return [try yaml.removing(mapping.entries.count > 1 ? entry : properties)]
        case .empty, .inline, .sequence:
            guard let displayName else { return [] }
            let line = yaml.entryLine("displayName", displayName.text, column: entry.column + unit)
            guard let edits = yaml.filling(entry, with: [line]) else {
                throw YAMLLines.Unsupported(reason: "The settings of \(entry.key) aren't a block mapping.")
            }
            return edits
        }
    }
}

// MARK: - Scalars

/// A string as YAML text: plain when Yams and Obsidian read it back as that same string, otherwise in single
/// quotes, and in double quotes only when it holds characters that need escapes. Line breaks become spaces,
/// since every value goes on one line.
struct ScalarText {
    enum Place {
        case key, value
        /// An item of a flow list like `[a, b]`, where commas and brackets need quotes too.
        case flowItem
    }

    /// The string as the caller passed it. A value already in the file that reads as this one stays as
    /// written, even when it runs over several lines.
    let requested: String
    let string: String
    let text: String
    let style: Node.Scalar.Style

    /// The scalar as a tree node, typed as text so that `123` stays a string.
    var node: Node { .scalar(.init(string, Tag(.str), style)) }

    /// Tries the styles in `order`, starting with the style of `existing`, the value this one replaces.
    init(_ requested: String, as place: Place, order: [Node.Scalar.Style] = [.plain, .singleQuoted], replacing existing: Node? = nil) throws(BaseError) {
        let string = String(requested.map { $0.isNewline ? " " : $0 })
        var order = order + [.doubleQuoted]
        if let style = existing?.scalar?.style, [.plain, .singleQuoted, .doubleQuoted].contains(style) {
            order = [style] + order.filter { $0 != style }
        }
        for style in order {
            guard let text = Self.text(string, style: style, place: place), Self.reads(text, as: string, place: place) else { continue }
            self.requested = requested
            self.string = string
            self.text = text
            self.style = style
            return
        }
        throw .invalidFile("Can't write “\(string)” in a base.")
    }

    private static func text(_ string: String, style: Node.Scalar.Style, place: Place) -> String? {
        switch style {
        case .plain:
            guard YAMLText.isPlain(string), place != .flowItem || !string.contains(where: ",[]{}".contains) else { return nil }
            return string
        case .singleQuoted:
            return "'" + string.replacingOccurrences(of: "'", with: "''") + "'"
        case .doubleQuoted:
            return YAMLText.quoted(string)
        default:
            return nil
        }
    }

    /// Whether Yams reads `text` in that place as `string`, typed as text.
    private static func reads(_ text: String, as string: String, place: Place) -> Bool {
        let yaml = switch place {
        case .key: text + ": x"
        case .value: "x: " + text
        case .flowItem: "x: [" + text + "]"
        }
        guard let node = try? Yams.compose(yaml: yaml), case .mapping(let mapping) = node,
              mapping.count == 1, let (key, value) = mapping.first else { return false }
        let read: Node? = switch place {
        case .key: key
        case .value: value
        case .flowItem: value.sequence.flatMap { $0.count == 1 ? $0[0] : nil }
        }
        return read == .scalar(.init(string, Tag(.str)))
    }
}

// MARK: - Finding views

extension Node {
    /// Whether `BaseFile.parse` reads this scalar as `text`. It reads formulas and summary names through
    /// `String(describing:)`, so a plain `10` already reads as "10" and can stay as written.
    func readsInBase(as text: String) -> Bool {
        scalar != nil && String(describing: any) == text
    }
}

extension Node.Mapping {
    /// The key spelled `key`, compared as text, so `'123'` matches as well as `123`.
    func existingKey(_ key: String) -> Node? {
        keys.first { $0.scalar?.string == key }
    }

    func view(_ index: Int) throws(BaseError) -> Node.Mapping {
        guard case .sequence(let views)? = self["views"], views.indices.contains(index), case .mapping(let view) = views[index] else {
            throw .invalidFile("This base has no view \(index + 1) to change.")
        }
        return view
    }

    mutating func updateView(_ index: Int, _ update: (inout Node.Mapping) throws(BaseError) -> Void) throws(BaseError) {
        var view = try self.view(index)
        try update(&view)
        guard case .sequence(var views)? = self["views"] else { return }
        views[index] = .mapping(view)
        self["views"] = .sequence(views)
    }
}

extension YAMLLines.Mapping {
    func entry(_ key: String) throws(YAMLLines.Unsupported) -> YAMLLines.Entry {
        guard let entry = self[key] else { throw YAMLLines.Unsupported(reason: "The lines have no \(key) where the tree does.") }
        return entry
    }
}

extension YAMLLines {
    /// Removes the entries with these keys from `container`'s mapping, or `container` itself when they're
    /// all it holds.
    func removing(_ keys: [String], from container: Entry) throws(Unsupported) -> [Edit] {
        guard case .mapping(let mapping) = container.value else {
            throw Unsupported(reason: "\(container.key) isn't a block mapping.")
        }
        var entries: [Entry] = []
        for key in keys { entries.append(try mapping.entry(key)) }
        if entries.count == mapping.entries.count { return [try removing(container)] }
        var edits: [Edit] = []
        for entry in entries { edits.append(try removing(entry)) }
        return edits
    }

    /// Removes the items at `indexes` from `container`'s list, or `container` itself when they're all it
    /// holds. `count` is how many items the tree has, which the lines have to match.
    func removing(items indexes: [Int], of count: Int, from container: Entry) throws(Unsupported) -> [Edit] {
        let found = switch container.value {
        case .sequence(let sequence): sequence.items.count
        case .inline(let list): try flowItems(of: list).count
        case .empty, .mapping: 0
        }
        guard found == count else { throw Unsupported(reason: "\(container.key) has \(found) items where the tree has \(count).") }
        if Set(indexes).count == count { return [try removing(container)] }
        switch container.value {
        case .sequence(let sequence):
            var edits: [Edit] = []
            for index in indexes { edits.append(try removing(sequence.items[index])) }
            return edits
        case .inline(let list):
            return [try removing(indexes, fromFlowList: list)]
        case .empty, .mapping:
            return []
        }
    }

    /// The keys of a base and of each of its views, in the order bases that Obsidian wrote usually have them.
    static let baseKeys = ["filters", "formulas", "properties", "summaries", "views"]
    static let viewKeys = ["type", "name", "filters", "groupBy", "groupOrder", "order", "sort", "limit", "summaries", "columnSize"]

    func view(_ index: Int) throws(Unsupported) -> Mapping {
        guard case .sequence(let views)? = root["views"]?.value, views.items.indices.contains(index),
              case .mapping(let view) = views.items[index].value else {
            throw Unsupported(reason: "View \(index + 1) isn't a block mapping in a block list.")
        }
        return view
    }
}
