import Foundation
import Yams

/// Changes a base's settings in place. Only the lines that change are touched, so comments, quoting, key
/// order, blank lines and CRLF line breaks stay as they were, and Obsidian reads the rest of the file as before.
///
/// Each change is made twice: on the tree Yams reads, which says what the file has to mean afterwards, and as
/// edits to the file's lines (see `YAMLLines`). The edited text is read back and has to mean exactly that
/// tree. When it doesn't, or the change lands where line edits aren't safe (inside a flow mapping, on an
/// anchor or alias, in a layout `YAMLLines` doesn't follow), `BaseFileRewrite` writes the whole file again
/// from the tree, and its comments are lost.
public enum BaseFileWriter {
    /// Sets the summary under one column of a view, or removes it when `name` is `nil`.
    public static func settingSummary(_ name: String?, forColumn key: String, inView index: Int, of original: String) throws(BaseError) -> String {
        try write(original) { root throws(BaseError) in try SummaryChange(name, column: key, view: index, in: root) }.text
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
            lhs == rhs
        case (.sequence(let lhs), .sequence(let rhs)):
            lhs.count == rhs.count && zip(lhs, rhs).allSatisfy { sameMeaning($0, $1) }
        case (.mapping(let lhs), .mapping(let rhs)):
            lhs.count == rhs.count && lhs.allSatisfy { pair in
                rhs.contains { $0.key == pair.key && sameMeaning($0.value, pair.value) }
            }
        default:
            false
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
        case .empty:
            guard let name else { return [] }
            return [yaml.inserting([yaml.entryLine(key.text, name.text, column: summaries.column + yaml.indentUnit)], after: summaries.line)]
        case .inline, .sequence:
            throw YAMLLines.Unsupported(reason: "The view's summaries aren't a block mapping.")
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

    let string: String
    let text: String
    let style: Node.Scalar.Style

    /// The scalar as a tree node, typed as text so that `123` stays a string.
    var node: Node { .scalar(.init(string, Tag(.str), style)) }

    /// Tries the styles in `order`, starting with the style of `existing`, the value this one replaces.
    init(_ string: String, as place: Place, order: [Node.Scalar.Style] = [.plain, .singleQuoted], replacing existing: Node? = nil) throws(BaseError) {
        let string = String(string.map { $0.isNewline ? " " : $0 })
        var order = order + [.doubleQuoted]
        if let style = existing?.scalar?.style, order.contains(style) {
            order = [style] + order.filter { $0 != style }
        }
        for style in order {
            guard let text = Self.text(string, style: style, place: place), Self.reads(text, as: string, place: place) else { continue }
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

extension YAMLLines {
    /// The keys of a base and of each of its views, in the order Obsidian writes them.
    static let baseKeys = ["filters", "formulas", "properties", "summaries", "views"]
    static let viewKeys = ["type", "name", "limit", "groupBy", "filters", "order", "sort", "summaries", "columnSize"]

    func view(_ index: Int) throws(Unsupported) -> Mapping {
        guard case .sequence(let views)? = root["views"]?.value, views.items.indices.contains(index),
              case .mapping(let view) = views.items[index].value else {
            throw Unsupported(reason: "View \(index + 1) isn't a block mapping in a block list.")
        }
        return view
    }
}
