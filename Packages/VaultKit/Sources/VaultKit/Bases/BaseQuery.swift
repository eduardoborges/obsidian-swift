import Foundation

/// What a base knows about one file: its properties, tags, links and file info.
public struct BaseRecord: Sendable {
    public let item: VaultItem
    let properties: [String: BaseValue]
    /// With their `#`: `#ficcao`. From the frontmatter and the text, but not from code.
    let tags: [String]
    /// Wikilinks, Markdown links to files in the vault and links in properties. Embeds and links inside code
    /// don't count.
    let links: [IndexedLink]
    /// `![[capa.png]]` and `![](capa.png)`.
    var embeds: [IndexedLink] = []
    let size: Int
    let created: Date?
    let modified: Date?
    /// Properties whose value can't be written back exactly, like a link with blanks inside its brackets,
    /// which would come back without them. The table doesn't let you edit them.
    var inexactKeys: Set<String> = []

    /// Reads the file. Notes get their frontmatter, tags and links; other files only their file info.
    public static func load(_ item: VaultItem) -> BaseRecord {
        let attributes = try? item.url.resourceValues(forKeys: [.fileSizeKey, .creationDateKey, .contentModificationDateKey])
        let text = item.kind == .note ? try? NoteStore.loadUncoordinated(item.url).text : nil
        return BaseRecord(
            item: item,
            text: text,
            size: attributes?.fileSize ?? 0,
            created: attributes?.creationDate,
            modified: attributes?.contentModificationDate
        )
    }

    /// The frontmatter as base values, and the keys whose values can't be written back exactly.
    static func properties(in text: String) -> (values: [String: BaseValue], inexactKeys: Set<String>) {
        guard let frontmatter = Frontmatter.find(in: text),
              let yaml = try? YAMLLoader.load(String(text[frontmatter.yamlRange])) as? [String: Any] else { return ([:], []) }
        return (yaml.mapValues { BaseValue(yaml: $0) }, Set(yaml.filter { !BaseValue.writesBackExactly($0.value) }.keys))
    }
}

extension BaseRecord {
    /// For a note, `text` is what the file holds. Other files pass `nil` and get only their file info.
    init(item: VaultItem, text: String?, size: Int, created: Date?, modified: Date?) {
        self = Self.read(item, text: text, size: size, created: created, modified: modified).record
    }

    /// Reads a note once for its record and for the metadata the index keeps, whose scan finds its links and
    /// tags outside code. Other files pass `nil` for `text` and get only their file info.
    static func read(
        _ item: VaultItem, text: String?, size: Int, created: Date?, modified: Date?
    ) -> (record: BaseRecord, scan: BodyScan?, metadata: NoteMetadata?) {
        guard let text else {
            let record = BaseRecord(item: item, properties: [:], tags: [], links: [], size: size, created: created, modified: modified)
            return (record, nil, nil)
        }
        var (properties, inexactKeys) = Self.properties(in: text)
        for (key, value) in properties where key.lowercased() != "tags" {
            properties[key] = value.readingDateText()
        }
        var scan = BodyScan(note: ParsedNote(text))
        scan.run()
        let metadata = NoteMetadata(scan: scan, properties: properties)
        let record = BaseRecord(
            item: item,
            properties: properties,
            tags: metadata.tags.map { "#" + $0 },
            links: metadata.links.filter { !$0.isEmbed },
            embeds: metadata.links.filter(\.isEmbed),
            size: size,
            created: created,
            modified: modified,
            inexactKeys: inexactKeys
        )
        return (record, scan, metadata)
    }
}

extension BaseRecord {
    /// The record with its properties read as the vault declares them, so a date property written as
    /// `'2026-11-01'` is a date.
    func typed(_ types: [String: PropertyType]) -> BaseRecord {
        guard !types.isEmpty else { return self }
        var properties = properties
        for (key, value) in properties {
            if let type = types[key] { properties[key] = type.reading(value) }
        }
        return BaseRecord(
            item: item, properties: properties, tags: tags, links: links, embeds: embeds, size: size, created: created,
            modified: modified, inexactKeys: inexactKeys
        )
    }
}

/// One view of a base, worked out: its columns, the rows that pass the filters, and the summary under each column.
public struct BaseTable: Sendable {
    public struct Column: Identifiable, Sendable {
        public let key: String
        public let title: String
        public var id: String { key }

        /// A note property, as opposed to a formula or file info, so its cells can be edited.
        public var isProperty: Bool {
            !key.hasPrefix("file.") && !key.hasPrefix("formula.") && !key.hasPrefix("this.")
        }
    }

    public struct Row: Identifiable, Sendable {
        public let item: VaultItem
        public let cells: [BaseValue]
        /// Property keys whose cells stay read-only, see `BaseRecord.inexactKeys`.
        public let readOnlyKeys: Set<String>
        /// The value of the view's `image` column, which a card shows as its cover. `nil` when the view has none.
        public var image: BaseValue? = nil
        public var id: String { item.path }
    }

    public struct Summary: Sendable {
        public let name: String
        public let value: BaseValue
    }

    /// The rows that share one value of the view's `groupBy` property, with their own summaries.
    public struct Group: Identifiable, Sendable {
        /// `.null` for the rows that have no value.
        public let value: BaseValue
        public let rows: [Row]
        public let summaries: [Summary?]
        public var id: String { value.isEmpty ? "" : value.text }
    }

    public let columns: [Column]
    /// Every row, in the order the table shows them, group after group.
    public let rows: [Row]
    /// `nil` when the view doesn't group its rows.
    public let groups: [Group]?
    /// One per column, `nil` where the view asks for none.
    public let summaries: [Summary?]
    /// Filters that failed. Each one hid its rows, so the table says why.
    public let problems: [String]
    /// The keys of the columns that line up on the right, as numbers do in a spreadsheet. See
    /// `BaseQuery.numericColumns(_:in:types:)`.
    public var numericColumns: Set<String> = []
    /// The type of each column's values, by key, which decides how its cells are edited and pasted and how the
    /// toolbar words its sort. See `BaseQuery.columnTypes(_:in:)`.
    public var columnTypes: [String: PropertyType] = [:]

    /// Whether each group shows its own summaries. As in Obsidian, a single group doesn't, since the summary bar
    /// under the table already gives the same totals.
    public var showsGroupSummaries: Bool {
        (groups?.count ?? 0) > 1 && summaries.contains { $0 != nil }
    }
}

/// Runs a base's filters, formulas and summaries over the vault.
public final class BaseQuery {
    let base: BaseFile
    let basePath: String
    /// The file `this` stands for: the base itself when it's open on its own, or the note that embeds it or
    /// holds it in a code block.
    let thisPath: String
    private(set) var records: [BaseRecord]
    private(set) var recordsByPath: [String: BaseRecord]
    let resolver: LinkResolver
    /// The property types `.obsidian/types.json` declares.
    let types: [String: PropertyType]
    private var parsed: [String: Result<BaseExpression, BaseError>] = [:]
    private var filterProblems: [String] = []
    /// Notes a view shows even when the filters leave them out, by the view's name, as a row just made in a table
    /// stays in Notion until it has the values the filters ask for. Only the view that made a row keeps it, and there
    /// the search and the limit don't hide it either.
    public var keptPaths: [String: Set<String>] = [:]
    /// The files that link to or embed each file. Worked out the first time a formula reads `file.backlinks`,
    /// since that resolves every link in the vault. The queries `with` makes have the same notes, so they
    /// share it, and a formula's preview doesn't work it out again at each keystroke.
    private(set) var backlinkMap = BacklinkMap()
    /// What `random()` gives each note, by path. Obsidian draws new numbers each time a view loads, so a
    /// note's number is the same in its filters, sort, group and cells until then.
    private var randomNumbers = RandomNumbers()

    /// Shared by a query and the ones `with` makes from it, so a number a formula's preview draws is the one
    /// the table shows once the formula is saved.
    private final class RandomNumbers {
        var byPath: [String: Double] = [:]
    }

    final class BacklinkMap {
        /// The paths of the files that link to each file, by its path.
        var sourcesByPath: [String: [String]]?
    }

    public init(
        base: BaseFile, basePath: String, records: [BaseRecord], resolver: LinkResolver, types: [String: PropertyType] = [:],
        thisPath: String? = nil
    ) {
        self.base = base
        self.basePath = basePath
        self.thisPath = thisPath ?? basePath
        self.types = types
        let records = records.map { $0.typed(types) }
        self.records = records
        self.resolver = resolver
        recordsByPath = Dictionary(records.map { ($0.item.path, $0) }, uniquingKeysWith: { first, _ in first })
    }

    public func table(for view: BaseFile.View) -> BaseTable {
        table(for: view, search: "")
    }

    /// The view's table. `search` keeps the rows whose shown values contain each of its words, as the
    /// toolbar's search field does without saving anything.
    public func table(for view: BaseFile.View, search: String) -> BaseTable {
        filterProblems = []
        let keys = view.order.isEmpty ? ["file.name"] : view.order
        // One evaluation per note serves the filters, the sort, the groups and the cells, so each formula runs
        // once per row.
        let candidates: [Candidate] = records.map { ($0, RowEvaluation(query: self, record: $0)) }
        let kept = keptPaths[view.name] ?? []
        var matching = candidates.filter { record, row in
            kept.contains(record.item.path)
                || [base.filters, view.filters].allSatisfy { filter in filter.map { row.passes($0) } ?? true }
        }
        matching = sorted(matching, by: view.sort)
        // Rows of the groups `groupOrder` hides are left out like filtered rows, so they don't count toward the
        // limit, the result count or the summaries.
        if let groupBy = view.groupBy, let groupOrder = view.groupOrder {
            let shown = Set(groupOrder.map(Self.groupKey))
            matching = matching.filter { shown.contains(Self.groupKey($0.row.column(groupBy.property))) }
        }
        // A made row past the limit stays too, in its place in the sort.
        if let limit = view.limit {
            matching = matching.enumerated().filter { $0.offset < limit || kept.contains($0.element.record.item.path) }.map(\.element)
        }

        var rows = matching.map { record, row in
            BaseTable.Row(
                item: record.item, cells: keys.map { row.column($0) }, readOnlyKeys: record.inexactKeys,
                image: view.layout.image.map { row.column($0) }
            )
        }
        var evaluations = matching.map(\.row)
        let columnTypes = columnTypes(keys, in: rows, vault: candidates.map(\.row))
        let numericColumns = numericColumns(keys, in: rows, types: columnTypes)
        let terms = BaseTable.searchTerms(in: search)
        if !terms.isEmpty {
            let found = rows.indices.filter { rows[$0].matches(terms, keys: keys) || kept.contains(rows[$0].item.path) }
            rows = found.map { rows[$0] }
            evaluations = found.map { evaluations[$0] }
        }
        var groups: [BaseTable.Group]?
        if let groupBy = view.groupBy {
            groups = grouped(rows, evaluations: evaluations, by: groupBy, order: view.groupOrder).map { value, rows in
                BaseTable.Group(value: value, rows: rows, summaries: summaries(of: rows, keys: keys, view: view))
            }
            rows = groups?.flatMap(\.rows) ?? rows
        }
        return BaseTable(
            columns: keys.map { .init(key: $0, title: base.title(for: $0)) },
            rows: rows,
            groups: groups,
            summaries: summaries(of: rows, keys: keys, view: view),
            problems: filterProblems,
            numericColumns: numericColumns,
            columnTypes: columnTypes
        )
    }

    /// The columns whose values in `rows` are all numbers, or, for a column with no value there, whose type in
    /// `types` is a number. `rows` are the view's rows before the search, so a search that finds nothing leaves
    /// each column where it was.
    private func numericColumns(_ keys: [String], in rows: [BaseTable.Row], types: [String: PropertyType]) -> Set<String> {
        Set(keys.indices.filter { index in
            let values = rows.map { $0.cells[index] }.filter { !$0.isEmpty }
            guard !values.isEmpty else { return types[keys[index]] == .number }
            return values.allSatisfy { if case .number = $0 { true } else { false } }
        }.map { keys[$0] })
    }

    /// The type of each column: the one the vault declares, or else the one most of its values in `rows` have.
    /// `rows` are the view's rows before the search, so a search never changes how a column is edited, pasted or
    /// sorted. A column with no value in them, as when the filters let no note in, goes by
    /// `typeWithoutValues(of:vault:)`, which reads `vault`, one evaluation per note.
    private func columnTypes(_ keys: [String], in rows: [BaseTable.Row], vault: [RowEvaluation]) -> [String: PropertyType] {
        var columnTypes: [String: PropertyType] = [:]
        for (index, key) in keys.enumerated() where columnTypes[key] == nil {
            let values = rows.map { $0.cells[index] }
            columnTypes[key] = types[key]
                ?? (values.allSatisfy(\.isEmpty) ? typeWithoutValues(of: key, vault: vault) : .inferred(forKey: key, from: values))
        }
        return columnTypes
    }

    /// The type of a column the view gives no value: a file field's own, or the one most notes in the vault give
    /// the property or the formula.
    private func typeWithoutValues(of key: String, vault: [RowEvaluation]) -> PropertyType {
        switch key {
        case "file.size": .number
        case "file.ctime", "file.mtime": .dateTime
        case "file.tags": .tags
        case "file.links": .list
        case _ where key.hasPrefix("formula."): .inferred(forKey: key, from: vault.map { $0.column(key) })
        default: BaseTable.Column(key: key, title: key).isProperty ? inferredType(of: key) : .text
        }
    }

    /// Rows follow the file names, like the file tree, unless the view sorts them.
    /// A note and the evaluation that works out its row.
    private typealias Candidate = (record: BaseRecord, row: RowEvaluation)

    private func sorted(_ rows: [Candidate], by sort: [BaseFile.View.Order]) -> [Candidate] {
        let keyed = rows.map { entry in (entry: entry, values: sort.map { entry.row.column($0.property) }) }
        return keyed.sorted { lhs, rhs in
            for (index, order) in sort.enumerated() {
                let result = Self.compare(lhs.values[index], rhs.values[index], ascending: order.ascending)
                if result != .orderedSame { return result == .orderedAscending }
            }
            return lhs.entry.record.item.name.localizedStandardCompare(rhs.entry.record.item.name) == .orderedAscending
        }.map(\.entry)
    }

    /// Groups keep the order of their rows. Rows whose values read the same share a group. With a
    /// `groupOrder`, the groups go in its order, and a value it lists that no row has still gets a group, so a
    /// new one shows before it holds anything. That group's value is the item as `groupOrder` writes it, and a
    /// group with rows takes its first row's value, as in Obsidian.
    private func grouped(
        _ rows: [BaseTable.Row], evaluations: [RowEvaluation], by order: BaseFile.View.Order, order groupOrder: [BaseValue]?
    ) -> [(BaseValue, [BaseTable.Row])] {
        var groups: [(value: BaseValue, rows: [BaseTable.Row])] = []
        var indexByText: [String: Int] = [:]
        for (row, evaluation) in zip(rows, evaluations) {
            let value = evaluation.column(order.property)
            let text = Self.groupKey(value)
            if let index = indexByText[text] {
                groups[index].rows.append(row)
            } else {
                indexByText[text] = groups.count
                groups.append((value.isEmpty ? .null : value, [row]))
            }
        }
        guard let groupOrder else {
            return groups
                .sorted { Self.compare($0.value, $1.value, ascending: order.ascending) == .orderedAscending }
                .map { ($0.value, $0.rows) }
        }
        var listed: Set<String> = []
        return groupOrder.compactMap { item in
            let text = Self.groupKey(item)
            guard listed.insert(text).inserted else { return nil }
            if let index = indexByText[text] { return (groups[index].value, groups[index].rows) }
            return (item, [])
        }
    }

    /// The text that names a value's group, as `groupOrder` lists it: empty for no value.
    public static func groupKey(_ value: BaseValue) -> String {
        value.isEmpty ? "" : value.text
    }

    /// Empty values go last in both directions. Values that can't be compared, like a number and a
    /// text, compare as text.
    static func compare(_ lhs: BaseValue, _ rhs: BaseValue, ascending: Bool) -> ComparisonResult {
        switch (lhs.isEmpty, rhs.isEmpty) {
        case (true, true): return .orderedSame
        case (true, false): return .orderedDescending
        case (false, true): return .orderedAscending
        case (false, false): break
        }
        let result = lhs.compare(rhs) ?? lhs.text.localizedStandardCompare(rhs.text)
        guard !ascending else { return result }
        switch result {
        case .orderedAscending: return .orderedDescending
        case .orderedDescending: return .orderedAscending
        case .orderedSame: return .orderedSame
        }
    }

    private func summaries(of rows: [BaseTable.Row], keys: [String], view: BaseFile.View) -> [BaseTable.Summary?] {
        keys.enumerated().map { index, key in
            view.summaries[key].map { name in
                BaseTable.Summary(name: name, value: summary(name, of: rows.map { $0.cells[index] }).replacingNaN(with: "\(name) isn't a number"))
            }
        }
    }

    /// The same notes under a changed base, so a new setting doesn't mean reading the vault again. `random()`
    /// keeps its numbers, so a formula's preview matches the table.
    public func with(_ base: BaseFile) -> BaseQuery {
        let query = BaseQuery(base: base, basePath: basePath, records: records, resolver: resolver, types: types, thisPath: thisPath)
        query.keepRandomNumbers(of: self)
        query.backlinkMap = backlinkMap
        query.keptPaths = keptPaths
        return query
    }

    /// Gives `random()` the numbers `other` gave each note, and the ones it gives later, for notes read again
    /// under the same view.
    public func keepRandomNumbers(of other: BaseQuery) {
        randomNumbers = other.randomNumbers
    }

    /// Draws new numbers for `random()`, as Obsidian does when a view loads.
    public func drawRandomNumbers() {
        randomNumbers = RandomNumbers()
    }

    /// The note's number for `random()`. Without a note, as in a summary, every call draws a new one.
    func randomNumber(for path: String?) -> Double {
        guard let path else { return Double.random(in: 0..<1) }
        if let number = randomNumbers.byPath[path] { return number }
        let number = Double.random(in: 0..<1)
        randomNumbers.byPath[path] = number
        return number
    }

    /// Property `key` of the file at `path`, as a property column shows it. `.null` when the file has none.
    public func property(_ key: String, ofFile path: String) -> BaseValue {
        recordsByPath[path]?.properties[key] ?? .null
    }

    /// Whether the query has read the file at `path`, whether or not a view shows it.
    public func hasRecord(atPath path: String) -> Bool {
        recordsByPath[path] != nil
    }

    /// Swaps in a fresh copy of a file the app just changed, so the table updates without reading the
    /// whole vault again.
    public func replace(_ record: BaseRecord) {
        let record = record.typed(types)
        let previous = recordsByPath[record.item.path]
        if let index = records.firstIndex(where: { $0.item.path == record.item.path }) {
            records[index] = record
        } else {
            records.append(record)
        }
        recordsByPath[record.item.path] = record
        // Other queries may share the map and still need it for their own notes, so this one gets a new map
        // instead of clearing it.
        if previous?.links ?? [] != record.links || previous?.embeds ?? [] != record.embeds {
            backlinkMap = BacklinkMap()
        }
    }

    /// The paths of the files with a link to or an embed of the file at `path`, as the backlinks pane finds
    /// them. A file's links to itself don't count.
    func backlinks(to path: String) -> [String] {
        if backlinkMap.sourcesByPath == nil {
            var sources: [String: Set<String>] = [:]
            for record in records {
                for link in record.links + record.embeds {
                    guard let target = resolver.resolve(link, from: record.item.path)?.path, target != record.item.path else { continue }
                    sources[target, default: []].insert(record.item.path)
                }
            }
            backlinkMap.sourcesByPath = sources.mapValues { $0.sorted { $0.localizedStandardCompare($1) == .orderedAscending } }
        }
        return backlinkMap.sourcesByPath?[path] ?? []
    }

    func reportFilterProblem(_ problem: String) {
        if !filterProblems.contains(problem) {
            filterProblems.append(problem)
        }
    }

    func expression(_ source: String) -> Result<BaseExpression, BaseError> {
        if let cached = parsed[source] { return cached }
        let result = Result { () throws(BaseError) in try BaseExpression.parse(source) }
        parsed[source] = result
        return result
    }

    // MARK: Summaries

    func summary(_ name: String, of values: [BaseValue]) -> BaseValue {
        // A summary the base defines wins over a built-in one of the same name, so a base can define its own
        // `Earliest`.
        if let formula = base.summaries[name] {
            let evaluation = RowEvaluation(query: self, record: nil)
            return evaluation.evaluate(formula, locals: ["values": .list(values)])
        }
        let numbers = values.compactMap { if case .number(let number) = $0 { number } else { nil } }
        let dates = values.compactMap { if case .date(let date) = $0 { date } else { nil } }
        let mean = numbers.isEmpty ? nil : numbers.reduce(0, +) / Double(numbers.count)

        switch name {
        case "Sum": return .number(numbers.reduce(0, +))
        case "Average": return mean.map(BaseValue.number) ?? .null
        case "Min": return numbers.min().map(BaseValue.number) ?? .null
        case "Max": return numbers.max().map(BaseValue.number) ?? .null
        case "Range":
            if let earliest = dates.min(), let latest = dates.max(), numbers.isEmpty {
                return .duration(BaseDuration(seconds: latest.timeIntervalSince(earliest)))
            }
            guard let min = numbers.min(), let max = numbers.max() else { return .null }
            return .number(max - min)
        case "Median":
            let sorted = numbers.sorted()
            guard !sorted.isEmpty else { return .null }
            let middle = sorted.count / 2
            return .number(sorted.count.isMultiple(of: 2) ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle])
        case "Stddev":
            // The docs don't say which kind, so this is the population deviation.
            guard let mean else { return .null }
            return .number((numbers.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(numbers.count)).squareRoot())
        case "Earliest": return dates.min().map(BaseValue.date) ?? .null
        case "Latest": return dates.max().map(BaseValue.date) ?? .null
        case "Checked": return .number(Double(values.filter { $0 == .bool(true) }.count))
        case "Unchecked": return .number(Double(values.filter { $0 == .bool(false) }.count))
        case "Empty": return .number(Double(values.filter(\.isEmpty).count))
        case "Filled": return .number(Double(values.filter { !$0.isEmpty }.count))
        case "Unique": return .number(Double(Set(values.filter { !$0.isEmpty }.map(\.text)).count))
        default: return .error("Unknown summary \(name)")
        }
    }
}

extension BaseValue {
    /// Whether `groupOrder` takes the two values for the same group, which it decides by their text.
    public func sameGroup(as other: BaseValue) -> Bool {
        BaseQuery.groupKey(self) == BaseQuery.groupKey(other)
    }
}

extension BaseFile {
    /// `kept`, a query's `keptPaths` under this base, once `other` replaces it. A view that `other` renames takes its
    /// rows to its new name, whether Rename View, its Undo or its Redo did it. Rows are kept by view name, so when
    /// another view has, or still has, one of the two names, the rows go to both names rather than leave a view.
    public func keptPaths(_ kept: [String: Set<String>], movedTo other: BaseFile) -> [String: Set<String>] {
        guard let renamed = renamedView(in: other), let rows = kept[renamed.old] else { return kept }
        var moved = kept
        if other.viewIndex(named: renamed.old) == nil {
            moved[renamed.old] = nil
        }
        moved[renamed.new, default: []].formUnion(rows)
        return moved
    }
}
