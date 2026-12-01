import Foundation

extension CanvasFile {
    /// Reads a canvas file. An empty file is an empty canvas, as in Obsidian. Throws only when the text
    /// isn't a JSON object. Anything else the app can't read goes in `problems`.
    public init(parsing text: String) throws(CanvasError) {
        self.init()
        guard !text.allSatisfy({ $0.isWhitespace || $0 == "\u{FEFF}" }) else { return }

        let value: OrderedJSON
        do {
            value = try JSONParser.parse(text)
        } catch {
            throw .invalidJSON(error)
        }
        guard let json = value.object else { throw .notAnObject }
        self.json = json

        var problems: [CanvasProblem] = []
        nodes = Self.entries("nodes", in: json, problems: &problems).compactMap { index, object in
            let node = CanvasNode(json: object, problems: &problems)
            if node == nil { problems.append(.unreadableEntry(key: "nodes", index: index)) }
            return node
        }
        edges = Self.entries("edges", in: json, problems: &problems).compactMap { index, object in
            let edge = CanvasEdge(json: object, problems: &problems)
            if edge == nil { problems.append(.unreadableEntry(key: "edges", index: index)) }
            return edge
        }

        let nodeIDs = Set(nodes.map(\.id))
        for edge in edges {
            for end in [edge.from, edge.to] where !nodeIDs.contains(end.node) {
                problems.append(.missingNode(edge: edge.id, node: end.node))
            }
        }
        for ids in [nodes.map(\.id), edges.map(\.id)] {
            var seen: Set<String> = []
            for id in ids where !seen.insert(id).inserted {
                problems.append(.duplicateID(id))
            }
        }
        self.problems = problems
    }

    /// The objects under `key`, with their place in the list. Entries that aren't objects are reported.
    private static func entries(
        _ key: String, in json: JSONObject, problems: inout [CanvasProblem]
    ) -> [(index: Int, object: JSONObject)] {
        guard let value = json[key] else { return [] }
        guard let items = value.array else {
            problems.append(.notAList(key: key))
            return []
        }
        return items.enumerated().compactMap { index, item in
            guard let object = item.object else {
                problems.append(.unreadableEntry(key: key, index: index))
                return nil
            }
            return (index, object)
        }
    }
}

extension CanvasNode {
    /// Obsidian's size for a node that has none.
    static let defaultSize = 100

    /// `nil` for an object without a string `id`.
    init?(json: JSONObject, problems: inout [CanvasProblem]) {
        guard let id = json["id"]?.string else { return nil }
        var reader = CanvasValueReader(id: id, json: json)

        let type = json["type"]?.string ?? ""
        let content: Content = switch type {
        case "text": .text(reader.required("text", default: ""))
        case "file": .file(reader.required("file", default: ""), subpath: reader.optional("subpath"))
        case "link": .link(reader.required("url", default: ""))
        case "group": .group(
            label: reader.optional("label"),
            background: reader.optional("background"),
            backgroundStyle: reader.optional("backgroundStyle", as: CanvasBackgroundStyle.init(rawValue:))
        )
        default: .unknown(type: type)
        }
        if case .unknown = content {
            reader.problems.append(.unknownNodeType(node: id, type: type))
        }

        self.init(
            id: id, content: content,
            x: reader.coordinate("x", default: 0),
            y: reader.coordinate("y", default: 0),
            width: reader.coordinate("width", default: Self.defaultSize),
            height: reader.coordinate("height", default: Self.defaultSize),
            color: reader.color("color")
        )
        self.json = json
        problems += reader.problems
    }
}

extension CanvasEdge {
    /// `nil` for an object without a string `id`, `fromNode` or `toNode`.
    init?(json: JSONObject, problems: inout [CanvasProblem]) {
        guard let id = json["id"]?.string,
              let fromNode = json["fromNode"]?.string,
              let toNode = json["toNode"]?.string else { return nil }
        var reader = CanvasValueReader(id: id, json: json)
        self.init(
            id: id,
            from: End(
                node: fromNode,
                side: reader.optional("fromSide", as: CanvasSide.init(rawValue:)),
                shape: reader.optional("fromEnd", as: CanvasEndShape.init(rawValue:)) ?? CanvasEndShape.none
            ),
            to: End(
                node: toNode,
                side: reader.optional("toSide", as: CanvasSide.init(rawValue:)),
                shape: reader.optional("toEnd", as: CanvasEndShape.init(rawValue:)) ?? CanvasEndShape.arrow
            ),
            color: reader.color("color"),
            label: reader.optional("label").flatMap(CanvasValue.label)
        )
        self.json = json
        problems += reader.problems
    }
}

/// Reads one node's or edge's values and notes the ones that break the spec. Writing uses the same rules
/// (see `CanvasValue`) to tell whether a value changed.
private struct CanvasValueReader {
    let id: String
    let json: JSONObject
    var problems: [CanvasProblem] = []

    mutating func required(_ key: String, default fallback: String) -> String {
        guard let value = CanvasValue.string(json[key]) else {
            problems.append(.invalidValue(id: id, key: key))
            return fallback
        }
        return value
    }

    mutating func optional(_ key: String) -> String? {
        optional(key) { $0 }
    }

    /// `nil` when the key is missing or `null`, as in Obsidian. A value that doesn't read is reported and
    /// taken as missing.
    mutating func optional<Value>(_ key: String, as read: (String) -> Value?) -> Value? {
        guard let value = json[key], value != .null else { return nil }
        guard let string = value.string, let result = read(string) else {
            problems.append(.invalidValue(id: id, key: key))
            return nil
        }
        return result
    }

    mutating func coordinate(_ key: String, default fallback: Int) -> Int {
        guard let value = CanvasValue.coordinate(json[key]) else {
            problems.append(.invalidValue(id: id, key: key))
            return fallback
        }
        return value
    }

    /// Any string reads, as Obsidian never rejects a color: one the app can't read draws without color.
    mutating func color(_ key: String) -> CanvasColor? {
        guard optional(key) != nil else { return nil }
        return CanvasValue.color(json[key])
    }
}

/// How a canvas reads its values, shared by reading and writing.
enum CanvasValue {
    static func string(_ value: OrderedJSON?) -> String? {
        value?.string
    }

    /// Rounds half up, as Obsidian does with `Math.round`, which also reads a number in a string. A value too
    /// large to place on a board doesn't read.
    static func coordinate(_ value: OrderedJSON?) -> Int? {
        let number = value?.number ?? value?.string.flatMap { Double($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        guard let number, fitsOnBoard(number) else { return nil }
        return Int((number + 0.5).rounded(.down))
    }

    /// Whether a number is small enough to place on a board, as a coordinate or size has to be.
    static func fitsOnBoard(_ number: Double) -> Bool {
        number.isFinite && abs(number) < 1e15
    }

    /// `nil` for an empty string too, which Obsidian takes for no color.
    static func color(_ value: OrderedJSON?) -> CanvasColor? {
        guard let string = value?.string, !string.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return CanvasColor(rawValue: string)
    }

    /// An empty label is no label: Obsidian neither draws nor saves it.
    static func label(_ string: String) -> String? {
        string.isEmpty ? nil : string
    }

    static func side(_ value: OrderedJSON?) -> CanvasSide? {
        value?.string.flatMap(CanvasSide.init(rawValue:))
    }

    static func endShape(_ value: OrderedJSON?) -> CanvasEndShape? {
        value?.string.flatMap(CanvasEndShape.init(rawValue:))
    }

    static func backgroundStyle(_ value: OrderedJSON?) -> CanvasBackgroundStyle? {
        value?.string.flatMap(CanvasBackgroundStyle.init(rawValue:))
    }
}
