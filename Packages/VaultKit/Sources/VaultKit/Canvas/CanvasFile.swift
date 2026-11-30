import Foundation

/// A JSON Canvas 1.0 file (jsoncanvas.org), the format of Obsidian's `.canvas` files.
///
/// Each node and edge keeps the JSON it was read from. Writing the canvas back rewrites only the values
/// that changed, so unknown keys, key order and the spelling of unchanged values stay as they were.
public struct CanvasFile: Equatable, Sendable {
    /// In the file's order, which the spec calls z-order, first at the bottom. Obsidian draws groups under
    /// the other nodes whatever their place, so a view stacks them by `nodesInDrawingOrder`.
    public var nodes: [CanvasNode]
    public var edges: [CanvasEdge]
    /// What the app couldn't read or show in the file. Those values stay in the file as written.
    public internal(set) var problems: [CanvasProblem] = []
    var json = JSONObject()

    public init(nodes: [CanvasNode] = [], edges: [CanvasEdge] = []) {
        self.nodes = nodes
        self.edges = edges
    }

    /// `false` when the file holds entries the app couldn't read, which writing it would drop.
    public var canBeSaved: Bool {
        !problems.contains(where: \.preventsSaving)
    }

    public func node(withID id: String) -> CanvasNode? {
        nodes.first { $0.id == id }
    }
}

public struct CanvasNode: Identifiable, Equatable, Sendable {
    public enum Content: Equatable, Sendable {
        /// Markdown.
        case text(String)
        /// A path from the vault root, and a `#heading` or `#^block` subpath.
        case file(String, subpath: String?)
        case link(String)
        /// `background` is the path of an image.
        case group(label: String?, background: String?, backgroundStyle: CanvasBackgroundStyle?)
        /// A type the app doesn't know, drawn as a placeholder. Empty when the node has no type.
        case unknown(type: String)
    }

    public var id: String
    public var content: Content
    public var x: Int
    public var y: Int
    public var width: Int
    public var height: Int
    public var color: CanvasColor?
    var json = JSONObject()

    public init(id: String, content: Content, x: Int, y: Int, width: Int, height: Int, color: CanvasColor? = nil) {
        self.id = id
        self.content = content
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.color = color
    }

    /// `text`, `file`, `link`, `group` or what an unknown node says.
    public var type: String {
        switch content {
        case .text: "text"
        case .file: "file"
        case .link: "link"
        case .group: "group"
        case .unknown(let type): type
        }
    }

    public var isGroup: Bool {
        if case .group = content { true } else { false }
    }
}

public struct CanvasEdge: Identifiable, Equatable, Sendable {
    public struct End: Equatable, Sendable {
        /// The node's id.
        public var node: String
        /// `nil` when the file leaves it out. The edge then meets the side that faces the other node.
        public var side: CanvasSide?
        public var shape: CanvasEndShape

        public init(node: String, side: CanvasSide? = nil, shape: CanvasEndShape) {
            self.node = node
            self.side = side
            self.shape = shape
        }
    }

    public var id: String
    /// Without an arrow unless the file says otherwise.
    public var from: End
    /// With an arrow unless the file says otherwise.
    public var to: End
    public var color: CanvasColor?
    public var label: String?
    var json = JSONObject()

    public init(id: String, from: End, to: End, color: CanvasColor? = nil, label: String? = nil) {
        self.id = id
        self.from = from
        self.to = to
        self.color = color
        self.label = label
    }
}

public enum CanvasSide: String, CaseIterable, Sendable {
    case top, right, bottom, left
}

public enum CanvasEndShape: String, CaseIterable, Sendable {
    case none, arrow
}

/// How a group draws its background image.
public enum CanvasBackgroundStyle: String, CaseIterable, Sendable {
    /// Fills the group, the default.
    case cover
    /// Keeps the image's aspect ratio.
    case ratio
    /// Tiles the image.
    case `repeat`
}

/// A node's or an edge's color as the file writes it: a preset from `"1"` to `"6"` or a hex color.
public struct CanvasColor: RawRepresentable, Hashable, Sendable {
    public enum Preset: Int, CaseIterable, Sendable {
        case red = 1, orange, yellow, green, cyan, purple
    }

    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public static func preset(_ preset: Preset) -> CanvasColor {
        CanvasColor(rawValue: String(preset.rawValue))
    }

    /// Written as `#rrggbb`, as Obsidian's color picker does.
    public static func rgb(red: UInt8, green: UInt8, blue: UInt8) -> CanvasColor {
        CanvasColor(rawValue: "#" + [red, green, blue].map { String(format: "%02x", $0) }.joined())
    }

    public var preset: Preset? {
        let value = rawValue.trimmingCharacters(in: .whitespaces)
        return Preset.allCases.first { String($0.rawValue) == value }
    }

    /// The color of a hex value, with or without `#` (`#f00`, `#ff0000`, `ff000080`, alpha ignored), or of
    /// `rgb(r, g, b)` or `r, g, b`, as Obsidian reads them. `nil` for a preset or any other number, and for
    /// `hsl()` and CSS color names, which Obsidian also draws but this app doesn't read yet.
    public var rgb: (red: UInt8, green: UInt8, blue: UInt8)? {
        let value = rawValue.trimmingCharacters(in: .whitespaces)
        // Obsidian takes digits alone for a preset, even ones that would read as hex.
        guard !value.allSatisfy({ $0.isASCII && $0.isWholeNumber }) else { return nil }

        let hasHash = value.hasPrefix("#")
        let hex = Array(hasHash ? value.dropFirst() : value[...])
        if hex.allSatisfy({ $0.isASCII && $0.isHexDigit }) {
            let pairs: [String] = switch (hex.count, hasHash) {
            case (3, true), (4, true): hex.prefix(3).map { String([$0, $0]) }
            case (6, _), (8, _): stride(from: 0, to: 6, by: 2).map { String(hex[$0...$0 + 1]) }
            default: []
            }
            return Self.color(pairs.compactMap { UInt8($0, radix: 16) })
        }

        let function = /(?i)rgba?\s*\(\s*([0-9]+)\s*,\s*([0-9]+)\s*,\s*([0-9]+)\s*(?:,\s*[0-9.]+\s*)?\)/
        let list = /([0-9]+)\s*,\s*([0-9]+)\s*,\s*([0-9]+)/
        guard let match = value.wholeMatch(of: function) ?? value.wholeMatch(of: list) else { return nil }
        return Self.color([match.1, match.2, match.3].compactMap { UInt8($0) })
    }

    private static func color(_ components: [UInt8]) -> (red: UInt8, green: UInt8, blue: UInt8)? {
        components.count == 3 ? (components[0], components[1], components[2]) : nil
    }

    /// A preset or a color whose value the app can read.
    public var isKnown: Bool {
        preset != nil || rgb != nil
    }
}

/// Something in a canvas file that the app can't read or show.
public enum CanvasProblem: Equatable, Sendable, CustomStringConvertible {
    /// `nodes` or `edges` isn't a list.
    case notAList(key: String)
    /// An entry in `nodes` or `edges` that isn't an object, or lacks its `id` (or an edge's `fromNode` or
    /// `toNode`). It isn't shown.
    case unreadableEntry(key: String, index: Int)
    /// Drawn as a placeholder.
    case unknownNodeType(node: String, type: String)
    /// A required key that's missing, or a value of the wrong kind. The node or edge shows with a default.
    case invalidValue(id: String, key: String)
    /// An edge to a node that isn't there. It isn't drawn.
    case missingNode(edge: String, node: String)
    case duplicateID(String)

    /// Saving the canvas would drop what the app couldn't read.
    public var preventsSaving: Bool {
        switch self {
        case .notAList, .unreadableEntry: true
        case .unknownNodeType, .invalidValue, .missingNode, .duplicateID: false
        }
    }

    public var description: String {
        switch self {
        case .notAList(let key):
            "“\(key)” isn't a list."
        case .unreadableEntry(let key, let index):
            "Entry \(index + 1) in “\(key)” can't be read."
        case .unknownNodeType(let node, let type):
            type.isEmpty ? "Node “\(node)” has no type." : "Node “\(node)” has the unknown type “\(type)”."
        case .invalidValue(let id, let key):
            "“\(key)” of “\(id)” is missing or isn't valid."
        case .missingNode(let edge, let node):
            "Edge “\(edge)” connects to “\(node)”, which isn't in the canvas."
        case .duplicateID(let id):
            "More than one node or edge has the id “\(id)”."
        }
    }
}

public enum CanvasError: Error, Equatable, Sendable, CustomStringConvertible {
    case invalidJSON(JSONParseError)
    /// The file is JSON, but not an object.
    case notAnObject

    public var description: String {
        switch self {
        case .invalidJSON(let error): "The file isn't valid JSON: \(error)."
        case .notAnObject: "The file is JSON, but not a canvas."
        }
    }
}
