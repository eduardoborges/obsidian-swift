import CoreGraphics
import Foundation

/// Cards and connections copied from a canvas, in the format Obsidian copies them under `obsidian/canvas`:
/// `{"nodes":[…],"edges":[…],"center":{"x":…,"y":…}}`, each node and edge as the file writes it. Keys the app
/// doesn't know come along.
public struct CanvasClipboard: Equatable, Sendable {
    /// The clipboard type Obsidian uses.
    public static let type = "obsidian/canvas"

    public var nodes: [CanvasNode]
    public var edges: [CanvasEdge]
    /// The middle of what was copied. A paste moves it to where the paste goes, and without it the cards keep their
    /// coordinates.
    public var center: CGPoint?

    public init(nodes: [CanvasNode], edges: [CanvasEdge], center: CGPoint?) {
        self.nodes = nodes
        self.edges = edges
        self.center = center
    }

    /// The nodes with these ids, in the file's order, and the edges between them, as Obsidian copies a selection.
    /// A group comes without the cards inside it, and an edge comes only with the nodes at both of its ends. `nil`
    /// when none of the ids is a node.
    public init?(copying ids: Set<String>, from canvas: CanvasFile) {
        var copied: Set<String> = []
        // The first node with an id is the one the board draws and selects.
        let nodes = canvas.nodes.filter { ids.contains($0.id) && copied.insert($0.id).inserted }
        guard let first = nodes.first else { return nil }
        let bounds = nodes.dropFirst().reduce(first.frame) { $0.union($1.frame) }
        self.init(
            nodes: nodes,
            edges: canvas.edges.filter { copied.contains($0.from.node) && copied.contains($0.to.node) },
            center: CGPoint(x: bounds.midX, y: bounds.midY)
        )
    }

    /// Reads what Obsidian or this app copied. `nil` unless the text is a JSON object with a list of nodes and a
    /// list of edges, and Obsidian pastes nothing in that case either. Entries that aren't objects are left out, and
    /// so is an edge without both ends. A center too far out to place on a board is left out too.
    public init?(parsing text: String) {
        guard let json = try? JSONParser.parse(text).object,
              let nodeItems = json["nodes"]?.array, let edgeItems = json["edges"]?.array else { return nil }
        var problems: [CanvasProblem] = []
        // A paste gives every node and edge a new id, so one copied without an id still pastes.
        let withID = { (object: JSONObject) in
            var object = object
            if object["id"]?.string == nil { object["id"] = .string("") }
            return object
        }
        let nodes = nodeItems.compactMap { $0.object.flatMap { CanvasNode(json: withID($0), problems: &problems) } }
        let edges = edgeItems.compactMap { $0.object.flatMap { CanvasEdge(json: withID($0), problems: &problems) } }
        let center = json["center"]?.object.flatMap { center -> CGPoint? in
            guard let x = center["x"]?.number, let y = center["y"]?.number,
                  CanvasValue.fitsOnBoard(x), CanvasValue.fitsOnBoard(y) else { return nil }
            return CGPoint(x: x, y: y)
        }
        self.init(nodes: nodes, edges: edges, center: center)
    }

    /// The JSON as Obsidian's `JSON.stringify` writes it, without spaces.
    public var text: String {
        var json = JSONObject()
        json["nodes"] = .array(nodes.map { .object($0.mergedJSON) })
        json["edges"] = .array(edges.map { .object($0.mergedJSON) })
        if let center {
            var point = JSONObject()
            point["x"] = .number(Self.number(center.x))
            point["y"] = .number(Self.number(center.y))
            json["center"] = .object(point)
        }
        return OrderedJSON.object(json).compactText
    }

    /// A number as JavaScript writes it: `125` rather than `125.0`.
    private static func number(_ value: CGFloat) -> String {
        if value == value.rounded(), abs(value) < 1e15 {
            return String(Int(value))
        }
        return String(Double(value))
    }
}

extension CanvasClipboard {
    /// What Paste adds to a canvas.
    public enum Paste: Equatable, Sendable {
        /// The files the pasteboard names, as a drop adds them.
        case files
        /// The picture, saved as `Pasted image ….png`.
        case picture
        /// Cards copied from a canvas.
        case cards
        /// The text, as a web page card or a text card.
        case text
    }

    /// What Paste adds to a canvas from a pasteboard holding these, or nil for nothing, in the order Obsidian 1.15's
    /// canvas checks them. A picture wins over text beside it, as a browser's Copy Image or copied spreadsheet cells
    /// leave both, where a note's paste keeps the cells as text (see `AttachmentImporter.paste`).
    public static func paste(hasFileURLs: Bool, hasPicture: Bool, hasCards: Bool, hasText: Bool) -> Paste? {
        if hasFileURLs { return .files }
        if hasPicture { return .picture }
        if hasCards { return .cards }
        return hasText ? .text : nil
    }
}

extension CanvasFile {
    /// Adds copied nodes on top of the others, moved so that the middle of what was copied lands on `point`, and
    /// the edges between them. Every node and edge gets a new id, and an edge to a node that didn't come along is
    /// left out, as in Obsidian. A node the move would take past the coordinates a canvas reads is left out too.
    /// Returns the new nodes' ids in the order they were added.
    @discardableResult
    public mutating func paste(_ clipboard: CanvasClipboard, centeredAt point: CGPoint) -> [String] {
        guard let dx = Self.pasteOffset(from: clipboard.center?.x, to: point.x),
              let dy = Self.pasteOffset(from: clipboard.center?.y, to: point.y) else { return [] }
        var maker = IDMaker(canvas: self)
        var newIDs: [String: String] = [:]
        var added: [String] = []
        for var node in clipboard.nodes {
            guard let x = Self.coordinate(node.x, movedBy: dx), let y = Self.coordinate(node.y, movedBy: dy) else { continue }
            let old = node.id
            node.id = maker.make()
            node.x = x
            node.y = y
            if !old.isEmpty { newIDs[old] = node.id }
            nodes.append(node)
            added.append(node.id)
        }
        for var edge in clipboard.edges {
            guard let from = newIDs[edge.from.node], let to = newIDs[edge.to.node] else { continue }
            edge.id = maker.make()
            edge.from.node = from
            edge.to.node = to
            edges.append(edge)
        }
        return added
    }

    /// How far a paste moves the cards along one axis, or nil when that's too far to count in whole units. It's
    /// rounded half up, the way the app reads a coordinate, and only once, so every card moves by the same amount.
    private static func pasteOffset(from center: CGFloat?, to target: CGFloat) -> Int? {
        guard let center else { return 0 }
        return Int(exactly: (target - center + 0.5).rounded(.down))
    }

    /// `value` moved by `offset`, or nil when the canvas couldn't read the result back.
    private static func coordinate(_ value: Int, movedBy offset: Int) -> Int? {
        let (moved, overflow) = value.addingReportingOverflow(offset)
        return !overflow && CanvasValue.coordinate(.int(moved)) == moved ? moved : nil
    }
}
