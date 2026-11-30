import Foundation
import Yams

/// One step into a base's YAML: a key of a mapping or the index of a list item.
enum YAMLStep: Hashable, ExpressibleByStringLiteral, ExpressibleByIntegerLiteral {
    case key(String)
    case index(Int)

    init(stringLiteral key: String) { self = .key(key) }
    init(integerLiteral index: Int) { self = .index(index) }
}

typealias YAMLPath = [YAMLStep]

// MARK: - Changes

/// Sets the value at a path: a key, added where the file usually has it when it's new along with any mappings
/// on the way, or a list item. A scalar written in place keeps its quoting and the comment after it. Anything
/// else takes the place of the old value's lines.
struct SetChange: BaseChange {
    let path: YAMLPath
    let value: Node
    /// What the file has there now, whose quoting a new scalar keeps.
    let existing: Node?

    init(_ path: YAMLPath, to value: Node, in root: Node.Mapping) {
        self.path = path
        self.value = value
        existing = Node.mapping(root).node(at: path[...])
    }

    func apply(to root: inout Node.Mapping) throws(BaseError) {
        try root.update(at: path) { (node: inout Node?) throws(BaseError) in node = value }
    }

    func edits(in yaml: YAMLLines) throws(YAMLLines.Unsupported) -> [YAMLLines.Edit] {
        if let missing = try yaml.firstMissingStep(of: path) {
            return try yaml.adding(value, at: path, from: missing)
        }
        return [try yaml.replacing(at: path, with: value, existing: existing)]
    }
}

/// Removes a key and its value.
struct RemoveKeyChange: BaseChange {
    let path: YAMLPath

    func apply(to root: inout Node.Mapping) throws(BaseError) {
        guard Node.mapping(root).node(at: path[...]) != nil else { return }
        try root.update(at: path) { (node: inout Node?) throws(BaseError) in node = nil }
    }

    func edits(in yaml: YAMLLines) throws(YAMLLines.Unsupported) -> [YAMLLines.Edit] {
        guard try yaml.firstMissingStep(of: path) == nil else { return [] }
        guard case .entry(let entry, _) = try yaml.place(of: path) else {
            throw YAMLLines.Unsupported(reason: "Only a key can be removed this way.")
        }
        return [try yaml.removing(entry)]
    }
}

/// Renames a key in place, as when a filter group turns from `and` into `or`.
struct RenameKeyChange: BaseChange {
    let path: YAMLPath
    let key: ScalarText

    init(_ path: YAMLPath, to key: String) throws(BaseError) {
        self.path = path
        self.key = try ScalarText(key, as: .key)
    }

    func apply(to root: inout Node.Mapping) throws(BaseError) {
        guard case .key(let old)? = path.last else { throw .invalidFile("Only a key can be renamed.") }
        try root.update(at: Array(path.dropLast())) { (node: inout Node?) throws(BaseError) in
            guard case .mapping(var mapping)? = node, let existing = mapping.existingKey(old),
                  let index = mapping.index(forKey: existing) else { throw .invalidFile("The base has no \(old) to rename.") }
            mapping[index] = (key.node, mapping[index].value)
            node = .mapping(mapping)
        }
    }

    func edits(in yaml: YAMLLines) throws(YAMLLines.Unsupported) -> [YAMLLines.Edit] {
        guard case .entry(let entry, _)? = try yaml.place(of: path) else {
            throw YAMLLines.Unsupported(reason: "The lines have no key to rename there.")
        }
        return [YAMLLines.Edit(range: yaml.keyRange(of: entry), replacement: key.text)]
    }
}

/// Puts an item into a list at `index`, or at its end, starting the list when the file has none.
struct InsertItemChange: BaseChange {
    let path: YAMLPath
    let index: Int?
    let value: Node

    func apply(to root: inout Node.Mapping) throws(BaseError) {
        try root.update(at: path) { (node: inout Node?) throws(BaseError) in
            switch node {
            case nil:
                node = .sequence([value])
            case .scalar(let scalar)? where Node.scalar(scalar).null != nil:
                node = .sequence([value])
            case .sequence(var sequence)?:
                sequence.insert(value, at: min(index ?? sequence.count, sequence.count))
                node = .sequence(sequence)
            default:
                throw .invalidFile("This setting isn't a list.")
            }
        }
    }

    func edits(in yaml: YAMLLines) throws(YAMLLines.Unsupported) -> [YAMLLines.Edit] {
        if let missing = try yaml.firstMissingStep(of: path) {
            return try yaml.adding(.sequence([value]), at: path, from: missing)
        }
        guard let list = try yaml.value(at: path[...]) else { return [] }
        switch list {
        case .sequence(let sequence):
            let lines = try yaml.itemLines(value, column: sequence.column)
            if let index, index < sequence.items.count {
                return [yaml.inserting(lines, before: yaml.firstLine(of: sequence.items[index], in: sequence))]
            }
            return [yaml.inserting(lines, after: sequence.lastLine)]
        // A list written like `[a, b]` stays that way. An empty `[]` becomes a block list, as the rest of the
        // file's lists are.
        case .inline(let inline) where inline.kind == .flowSequence && value.scalar != nil && (try? yaml.flowItems(of: inline))?.isEmpty == false:
            let text = try yaml.scalarText(value, as: .flowItem)
            let items = try yaml.flowItems(of: inline)
            guard let index, index < items.count else { return [try yaml.appending([text], toFlowList: inline)] }
            let separator = items.count > 1 ? String(yaml.text[items[0].upperBound..<items[1].lowerBound]) : ", "
            return [YAMLLines.Edit(range: items[index].lowerBound..<items[index].lowerBound, replacement: text + separator)]
        case .empty, .inline:
            guard case .entry(let entry, _)? = try yaml.place(of: path),
                  let edits = yaml.filling(entry, with: try yaml.itemLines(value, column: entry.column + yaml.listIndent)) else {
                throw YAMLLines.Unsupported(reason: "The list holds something else.")
            }
            return edits
        case .mapping:
            throw YAMLLines.Unsupported(reason: "The setting is a mapping, not a list.")
        }
    }
}

/// Takes an item out of a list. A list left empty loses its key, or stays as `[]` where an empty list means
/// something, like a `groupOrder` that hides every group.
struct RemoveItemChange: BaseChange {
    enum WhenEmpty {
        case removeKey, keepEmptyList
    }

    let path: YAMLPath
    let index: Int
    let whenEmpty: WhenEmpty

    func apply(to root: inout Node.Mapping) throws(BaseError) {
        try root.update(at: path) { (node: inout Node?) throws(BaseError) in
            guard case .sequence(var sequence)? = node, sequence.indices.contains(index) else {
                throw .invalidFile("The list has no item \(index + 1) to remove.")
            }
            sequence.remove(at: index)
            node = sequence.isEmpty && whenEmpty == .removeKey ? nil : .sequence(sequence)
        }
    }

    func edits(in yaml: YAMLLines) throws(YAMLLines.Unsupported) -> [YAMLLines.Edit] {
        guard case .entry(let entry, _)? = try yaml.place(of: path) else {
            throw YAMLLines.Unsupported(reason: "The list isn't under a key.")
        }
        let count: Int
        switch entry.value {
        case .sequence(let sequence): count = sequence.items.count
        case .inline(let inline) where inline.kind == .flowSequence: count = try yaml.flowItems(of: inline).count
        default: throw YAMLLines.Unsupported(reason: "\(entry.key) isn't a list.")
        }
        if count == 1, whenEmpty == .removeKey {
            return [try yaml.removing(entry)]
        }
        switch entry.value {
        case .sequence(let sequence) where count == 1:
            // `key: []`, written where the key's value was.
            let end = yaml.lines[sequence.lastLine].end
            return [YAMLLines.Edit(range: entry.colonEnd..<end, replacement: " []")]
        case .sequence(let sequence):
            return [try yaml.removing(sequence.items[index])]
        case .inline(let inline):
            return [try yaml.removing([index], fromFlowList: inline)]
        case .empty, .mapping:
            return []
        }
    }
}

/// Moves a list item to `destination`, its index once moved. Its lines move whole, with the comments right
/// above it.
struct MoveItemChange: BaseChange {
    let path: YAMLPath
    let source: Int
    let destination: Int

    func apply(to root: inout Node.Mapping) throws(BaseError) {
        try root.update(at: path) { (node: inout Node?) throws(BaseError) in
            guard case .sequence(var sequence)? = node, sequence.indices.contains(source), sequence.indices.contains(destination) else {
                throw .invalidFile("The list has no item \(source + 1) to move.")
            }
            let item = sequence.remove(at: source)
            sequence.insert(item, at: destination)
            node = .sequence(sequence)
        }
    }

    func edits(in yaml: YAMLLines) throws(YAMLLines.Unsupported) -> [YAMLLines.Edit] {
        guard source != destination else { return [] }
        switch try yaml.value(at: path[...]) {
        case .sequence(let sequence)?:
            let moved = sequence.items[source]
            let first = yaml.firstLine(of: moved, in: sequence)
            let text = String(yaml.text[yaml.lines[first].start..<yaml.lines[moved.lastLine].end])
            let insertion = destination < source
                ? yaml.inserting([text], before: yaml.firstLine(of: sequence.items[destination], in: sequence))
                : yaml.inserting([text], after: sequence.items[destination].lastLine)
            return [yaml.removingLines(first, through: moved.lastLine), insertion]
        case .inline(let inline)? where inline.kind == .flowSequence:
            let items = try yaml.flowItems(of: inline)
            var texts = items.map { String(yaml.text[$0]) }
            texts.insert(texts.remove(at: source), at: destination)
            let separator = items.count > 1 ? String(yaml.text[items[0].upperBound..<items[1].lowerBound]) : ", "
            return [YAMLLines.Edit(range: items[0].lowerBound..<items[items.count - 1].upperBound, replacement: texts.joined(separator: separator))]
        default:
            throw YAMLLines.Unsupported(reason: "The setting isn't a list the lines can reorder.")
        }
    }
}

/// Puts a copy of view `index` right after it, under another name. The copy's lines are the view's own, so
/// its comments and quoting come along.
struct DuplicateViewChange: BaseChange {
    let index: Int
    let name: ScalarText

    init(_ index: Int, named name: String) throws(BaseError) {
        self.index = index
        self.name = try ScalarText(name, as: .value)
    }

    func apply(to root: inout Node.Mapping) throws(BaseError) {
        var copy = try root.view(index)
        copy[copy.existingKey("name") ?? Node.text("name")] = name.node
        try root.update(at: ["views"]) { (node: inout Node?) throws(BaseError) in
            guard case .sequence(var views)? = node else { throw .invalidFile("This base has no views.") }
            views.insert(.mapping(copy), at: index + 1)
            node = .sequence(views)
        }
    }

    func edits(in yaml: YAMLLines) throws(YAMLLines.Unsupported) -> [YAMLLines.Edit] {
        guard case .sequence(let views)? = yaml.root["views"]?.value, views.items.indices.contains(index),
              case .mapping(let view) = views.items[index].value else {
            throw YAMLLines.Unsupported(reason: "View \(index + 1) isn't a block mapping in a block list.")
        }
        let item = views.items[index]
        let start = yaml.lines[item.line].start
        let end = yaml.lines[item.lastLine].end
        var copy: String
        if let entry = view["name"] {
            guard case .inline(let inline) = entry.value, inline.kind != .other, inline.line == entry.line, inline.lastLine == entry.line else {
                throw YAMLLines.Unsupported(reason: "The view's name isn't on one line.")
            }
            copy = String(yaml.text[start..<inline.range.lowerBound]) + name.text + String(yaml.text[inline.range.upperBound..<end])
        } else {
            copy = String(yaml.text[start..<end]) + yaml.newline + yaml.entryLine("name", name.text, column: view.column)
        }
        return [yaml.inserting([copy], after: item.lastLine)]
    }
}

// MARK: - Building nodes

extension Node {
    /// Text, on one line as the writer puts every value.
    static func text(_ string: String) -> Node {
        .scalar(.init(String(string.map { $0.isNewline ? " " : $0 }), Tag(.str)))
    }

    static func integer(_ number: Int) -> Node {
        .scalar(.init(String(number), Tag(.int)))
    }

    static func boolean(_ bool: Bool) -> Node {
        .scalar(.init(bool ? "true" : "false", Tag(.bool)))
    }

    static var nullValue: Node { .scalar(.init("null", Tag(.null))) }

    static func mapping(_ pairs: [(String, Node)]) -> Node {
        .mapping(Node.Mapping(pairs.map { (Node.text($0.0), $0.1) }))
    }

    /// The node at `path`, or `nil` when the tree has nothing there.
    func node(at path: ArraySlice<YAMLStep>) -> Node? {
        guard let step = path.first else { return self }
        switch (step, self) {
        case (.key(let key), .mapping(let mapping)):
            return mapping.existingKey(key).flatMap { mapping[$0] }?.node(at: path.dropFirst())
        case (.index(let index), .sequence(let sequence)):
            return sequence.indices.contains(index) ? sequence[index].node(at: path.dropFirst()) : nil
        default:
            return nil
        }
    }
}

extension Node.Mapping {
    /// Changes the value at `path`. `update` gets `nil` for a key that isn't there, and setting `nil` removes
    /// the key. Keys missing on the way become mappings.
    mutating func update(at path: YAMLPath, _ update: (inout Node?) throws(BaseError) -> Void) throws(BaseError) {
        guard case .mapping(let mapping)? = try Self.updating(.mapping(self), at: path[...], update) else {
            throw .invalidFile("A base file has to be a YAML mapping.")
        }
        self = mapping
    }

    private static func updating(
        _ node: Node?, at path: ArraySlice<YAMLStep>, _ update: (inout Node?) throws(BaseError) -> Void
    ) throws(BaseError) -> Node? {
        guard let step = path.first else {
            var node = node
            try update(&node)
            return node
        }
        switch step {
        case .key(let key):
            var mapping: Node.Mapping
            switch node {
            case .mapping(let found)?: mapping = found
            case nil: mapping = [:]
            case let scalar? where scalar.null != nil: mapping = [:]
            default: throw .invalidFile("\(key) is inside something that isn't a mapping.")
            }
            let existing = mapping.existingKey(key)
            mapping[existing ?? Node.text(key)] = try updating(existing.flatMap { mapping[$0] }, at: path.dropFirst(), update)
            return .mapping(mapping)
        case .index(let index):
            guard case .sequence(var sequence)? = node, sequence.indices.contains(index) else {
                throw .invalidFile("The list has no item \(index + 1).")
            }
            guard let item = try updating(sequence[index], at: path.dropFirst(), update) else {
                throw .invalidFile("A list item can't be removed this way.")
            }
            sequence[index] = item
            return .sequence(sequence)
        }
    }
}

// MARK: - Finding and writing lines

extension YAMLLines {
    /// Where a path's value sits in the lines.
    enum Place {
        case entry(Entry, of: Mapping)
        case item(Int, of: Sequence)
        /// An item of a flow list on one line, like `[a, b]`.
        case flowItem(Int, of: Inline)
    }

    /// The value at `path`: the top-level mapping for an empty one, `nil` when a key on the way isn't there.
    func value(at path: ArraySlice<YAMLStep>) throws(Unsupported) -> Value? {
        var value = Value.mapping(root)
        for step in path {
            switch (step, value) {
            case (.key(let key), .mapping(let mapping)):
                guard let entry = mapping[key] else { return nil }
                value = entry.value
            case (.key, .empty):
                return nil
            case (.key, .inline(let inline)) where isNull(inline):
                return nil
            case (.index(let index), .sequence(let sequence)) where sequence.items.indices.contains(index):
                value = sequence.items[index].value
            default:
                throw Unsupported(reason: "The lines don't hold the setting as a block the writer follows.")
            }
        }
        return value
    }

    func place(of path: YAMLPath) throws(Unsupported) -> Place? {
        guard let last = path.last, let parent = try value(at: path.dropLast()) else { return nil }
        switch (last, parent) {
        case (.key(let key), .mapping(let mapping)):
            return mapping[key].map { .entry($0, of: mapping) }
        case (.index(let index), .sequence(let sequence)) where sequence.items.indices.contains(index):
            return .item(index, of: sequence)
        case (.index(let index), .inline(let inline)) where inline.kind == .flowSequence:
            return try flowItems(of: inline).indices.contains(index) ? .flowItem(index, of: inline) : nil
        case (.key, .empty):
            return nil
        case (.key, .inline(let inline)) where isNull(inline):
            return nil
        default:
            throw Unsupported(reason: "The lines don't hold the setting as a block the writer follows.")
        }
    }

    /// The index of the first step whose key the lines don't have, or `nil` when they have the whole path.
    func firstMissingStep(of path: YAMLPath) throws(Unsupported) -> Int? {
        for end in path.indices {
            if try value(at: path[...end]) == nil { return end }
        }
        return nil
    }

    /// Writes `value` at `path`, whose keys from `missing` on aren't in the file yet: one new entry in the
    /// mapping that is, holding mappings down to the value.
    func adding(_ value: Node, at path: YAMLPath, from missing: Int) throws(Unsupported) -> [Edit] {
        guard case .key(let key) = path[missing] else { throw Unsupported(reason: "A list item can't be added this way.") }
        var nested = value
        for step in path[(missing + 1)...].reversed() {
            guard case .key(let inner) = step else { throw Unsupported(reason: "A list item can't be added this way.") }
            nested = .mapping([(inner, nested)])
        }
        let parentPath = Array(path[..<missing])
        switch try self.value(at: parentPath[...]) {
        case .mapping(let mapping)?:
            let lines = try entryLines(try keyText(key), nested, column: mapping.column)
            return [inserting(lines, key: key, into: mapping, order: Self.keyOrder(under: parentPath))]
        case .empty?, .inline?:
            guard case .entry(let owner, _)? = try place(of: parentPath),
                  let edits = filling(owner, with: try entryLines(try keyText(key), nested, column: owner.column + indentUnit)) else {
                throw Unsupported(reason: "The setting holds something other than a mapping.")
            }
            return edits
        case .sequence?, nil:
            throw Unsupported(reason: "The setting holds something other than a mapping.")
        }
    }

    /// Puts `value` where the value at `path` is. A scalar written in place stays in place, keeping the comment
    /// after it.
    func replacing(at path: YAMLPath, with value: Node, existing: Node?) throws(Unsupported) -> Edit {
        switch try place(of: path) {
        case .entry(let entry, _)?:
            if value.scalar != nil, case .inline(let inline) = entry.value, inline.line == entry.line, inline.lastLine == entry.line {
                return try replacingValue(of: entry, with: try scalarText(value, as: .value, replacing: existing))
            }
            if value.scalar != nil, case .empty = entry.value {
                return try replacingValue(of: entry, with: try scalarText(value, as: .value, replacing: existing))
            }
            let keyRange = keyRange(of: entry)
            let lines = try entryLines(String(text[keyRange]), value, column: entry.column)
            return replacing(from: keyRange.lowerBound, through: entry.lastLine, with: lines)
        case .item(let index, let sequence)?:
            let item = sequence.items[index]
            if value.scalar != nil, case .inline(let inline) = item.value, inline.kind != .other, inline.line == item.line, inline.lastLine == item.line {
                return Edit(range: inline.range, replacement: try scalarText(value, as: .value, replacing: existing))
            }
            let dash = text.index(lines[item.line].start, offsetBy: sequence.column)
            return replacing(from: dash, through: item.lastLine, with: try itemLines(value, column: sequence.column))
        case .flowItem(let index, let inline)?:
            guard value.scalar != nil else { throw Unsupported(reason: "Only a scalar goes into a flow list.") }
            return Edit(range: try flowItems(of: inline)[index], replacement: try scalarText(value, as: .flowItem, replacing: existing))
        case nil:
            throw Unsupported(reason: "The lines have nothing there to replace.")
        }
    }

    /// The new lines in place of the text from `start`, where an entry's key or an item's dash is, to the end
    /// of `lastLine`. The first line's indent is already in the file.
    private func replacing(from start: String.Index, through lastLine: Int, with newLines: [String]) -> Edit {
        var newLines = newLines
        newLines[0] = String(newLines[0].drop { $0 == " " })
        return Edit(range: start..<lines[lastLine].end, replacement: newLines.joined(separator: newline))
    }

    /// The key as the file writes it, quotes and all.
    func keyRange(of entry: Entry) -> Range<String.Index> {
        let start = text.index(lines[entry.line].start, offsetBy: entry.column)
        var end = text.index(before: entry.colonEnd)
        while end > start, text[text.index(before: end)] == " " || text[text.index(before: end)] == "\t" {
            end = text.index(before: end)
        }
        return start..<end
    }

    /// An item's dash line, or the comments right above it, which most likely describe it.
    func firstLine(of item: Item, in sequence: Sequence) -> Int {
        var line = item.line
        while line > bodyStart, lines[line - 1].isComment, lines[line - 1].indent == sequence.column { line -= 1 }
        return line
    }

    // MARK: Writing nodes

    /// `key: value`, or `key:` with the value's lines under it, at `column`.
    func entryLines(_ keyText: String, _ value: Node, column: Int) throws(Unsupported) -> [String] {
        switch value {
        case .scalar:
            return [entryLine(keyText, try scalarText(value, as: .value), column: column)]
        case .sequence(let sequence) where sequence.isEmpty:
            return [entryLine(keyText, "[]", column: column)]
        case .mapping(let mapping) where mapping.isEmpty:
            return [entryLine(keyText, "{}", column: column)]
        case .sequence(let sequence):
            var lines = [entryLine(keyText, column: column)]
            for item in sequence { lines += try itemLines(item, column: column + listIndent) }
            return lines
        case .mapping(let mapping):
            var lines = [entryLine(keyText, column: column)]
            for (key, value) in mapping {
                guard let key = key.string else { throw Unsupported(reason: "A key isn't text.") }
                lines += try entryLines(try self.keyText(key), value, column: column + indentUnit)
            }
            return lines
        case .alias:
            throw Unsupported(reason: "The writer doesn't write aliases.")
        }
    }

    /// `- value` with its dash at `column`. A mapping's first key goes on the dash's line.
    func itemLines(_ value: Node, column: Int) throws(Unsupported) -> [String] {
        let dash = String(repeating: " ", count: column) + "- "
        switch value {
        case .scalar:
            return [itemLine(try scalarText(value, as: .value), column: column)]
        case .sequence(let sequence) where sequence.isEmpty:
            return [itemLine("[]", column: column)]
        case .mapping(let mapping) where mapping.isEmpty:
            return [itemLine("{}", column: column)]
        case .mapping(let mapping):
            // The entries sit two columns right of the dash, and the first one goes on the dash's line.
            var lines: [String] = []
            for (key, value) in mapping {
                guard let key = key.string else { throw Unsupported(reason: "A key isn't text.") }
                lines += try entryLines(try keyText(key), value, column: column + 2)
            }
            lines[0] = dash + lines[0].dropFirst(column + 2)
            return lines
        case .sequence(let sequence):
            var lines = [String(repeating: " ", count: column) + "-"]
            for item in sequence { lines += try itemLines(item, column: column + 2) }
            return lines
        case .alias:
            throw Unsupported(reason: "The writer doesn't write aliases.")
        }
    }

    /// Text as `ScalarText` writes it. Numbers, booleans and nulls go in as they are.
    func scalarText(_ node: Node, as place: ScalarText.Place, replacing existing: Node? = nil) throws(Unsupported) -> String {
        guard let scalar = node.scalar else { throw Unsupported(reason: "Not a scalar.") }
        // Yams gives each scalar it reads its resolved tag, and the writer's own nodes carry theirs.
        guard node.tag.rawValue == Tag.Name.str.rawValue else { return scalar.string }
        do {
            return try ScalarText(scalar.string, as: place, replacing: existing).text
        } catch {
            throw Unsupported(reason: error.message)
        }
    }

    private func keyText(_ key: String) throws(Unsupported) -> String {
        do {
            return try ScalarText(key, as: .key).text
        } catch {
            throw Unsupported(reason: error.message)
        }
    }

    private func isNull(_ inline: Inline) -> Bool {
        inline.kind == .plain && ["null", "Null", "NULL", "~"].contains(text[inline.range])
    }

    /// The order keys are usually written in under `path`: the base's own, or a view's.
    static func keyOrder(under path: YAMLPath) -> [String] {
        if path.isEmpty { return baseKeys }
        if path.count == 2, path[0] == .key("views"), case .index = path[1] { return viewKeys }
        return []
    }
}
