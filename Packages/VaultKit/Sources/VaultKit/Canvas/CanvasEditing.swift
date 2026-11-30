import CoreGraphics
import Foundation

// Changes to a canvas, as the board makes them. Each one keeps the keys the app doesn't know, so a node or edge
// that's moved, recolored or copied writes back what another app put in it.

/// Which ends of a connection have an arrow, as Obsidian's Line Direction menu names it.
public enum CanvasEdgeDirection: CaseIterable, Sendable {
    /// No arrows.
    case nondirectional
    /// One arrow, at the end, which a new connection gets.
    case unidirectional
    /// An arrow at each end.
    case bidirectional
}

extension CanvasEdge {
    /// An edge with its one arrow at the start still counts as one way, and keeps that arrow when set to it.
    public var direction: CanvasEdgeDirection {
        get {
            switch (from.shape, to.shape) {
            case (.none, .none): .nondirectional
            case (.arrow, .arrow): .bidirectional
            default: .unidirectional
            }
        }
        set {
            guard newValue != direction else { return }
            switch newValue {
            case .nondirectional: (from.shape, to.shape) = (.none, .none)
            case .unidirectional: (from.shape, to.shape) = (.none, .arrow)
            case .bidirectional: (from.shape, to.shape) = (.arrow, .arrow)
            }
        }
    }
}

extension CanvasNode {
    /// What a new text card measures, as in Obsidian.
    public static let textCardSize = CGSize(width: 250, height: 60)
    /// What a new note, media or web page card measures, as in Obsidian.
    public static let fileCardSize = CGSize(width: 400, height: 400)
    /// How small a resize can make a card.
    public static let minimumSize = CGSize(width: 50, height: 30)

    /// A node at `frame`, rounded to whole units as the file stores them.
    public init(id: String, content: Content, frame: CGRect, color: CanvasColor? = nil) {
        let frame = frame.standardized
        self.init(
            id: id, content: content,
            x: Int(frame.minX.rounded()), y: Int(frame.minY.rounded()),
            width: Int(frame.width.rounded()), height: Int(frame.height.rounded()),
            color: color
        )
    }

    /// Places the node at `frame`, rounded to whole units.
    public mutating func setFrame(_ frame: CGRect) {
        let frame = frame.standardized
        x = Int(frame.minX.rounded())
        y = Int(frame.minY.rounded())
        width = Int(frame.width.rounded())
        height = Int(frame.height.rounded())
    }

    /// The side nearest the point, where a connection dropped on the node meets it.
    public func side(nearest point: CGPoint) -> CanvasSide {
        let frame = frame
        func distance(_ side: CanvasSide) -> CGFloat {
            switch side {
            case .top, .bottom:
                let y = side == .top ? frame.minY : frame.maxY
                let dx = max(frame.minX - point.x, 0, point.x - frame.maxX)
                return hypot(dx, point.y - y)
            case .left, .right:
                let x = side == .left ? frame.minX : frame.maxX
                let dy = max(frame.minY - point.y, 0, point.y - frame.maxY)
                return hypot(point.x - x, dy)
            }
        }
        return CanvasSide.allCases.min { distance($0) < distance($1) }!
    }
}

extension CanvasSide {
    public var opposite: CanvasSide {
        switch self {
        case .top: .bottom
        case .right: .left
        case .bottom: .top
        case .left: .right
        }
    }
}

extension CanvasFile {
    // MARK: Ids

    /// A new id, 16 lowercase hex digits as Obsidian makes them, that no node or edge has yet.
    public func newID() -> String {
        var generator = SystemRandomNumberGenerator()
        return newID(using: &generator)
    }

    public func newID(using generator: inout some RandomNumberGenerator) -> String {
        var ids = IDMaker(canvas: self)
        return ids.make(using: &generator)
    }

    /// The rectangle around the nodes with these ids. `nil` when none of them is in the canvas.
    public func frame(of ids: Set<String>) -> CGRect? {
        let frames = nodes.filter { ids.contains($0.id) }.map(\.frame)
        return frames.dropFirst().reduce(frames.first) { $0?.union($1) }
    }

    // MARK: Adding

    /// Adds a node with a new id on top of the others and returns it.
    @discardableResult
    public mutating func addNode(_ content: CanvasNode.Content, frame: CGRect, color: CanvasColor? = nil) -> CanvasNode {
        let node = CanvasNode(id: newID(), content: content, frame: frame, color: color)
        nodes.append(node)
        return node
    }

    /// Connects two nodes, with an arrow at `to`'s end, as a new connection in Obsidian has.
    @discardableResult
    public mutating func connect(from: String, side fromSide: CanvasSide, to: String, side toSide: CanvasSide) -> CanvasEdge {
        let edge = CanvasEdge(
            id: newID(),
            from: .init(node: from, side: fromSide, shape: .none),
            to: .init(node: to, side: toSide, shape: .arrow)
        )
        edges.append(edge)
        return edge
    }

    /// Connects two nodes by the sides that face each other, for Connect To…, which has no handle to drag from.
    /// `nil` when either node isn't in the canvas.
    @discardableResult
    public mutating func connect(from: String, to: String) -> CanvasEdge? {
        guard let source = node(withID: from), let target = node(withID: to) else { return nil }
        return connect(from: from, side: source.side(facing: target), to: to, side: target.side(facing: source))
    }

    /// A connection dropped on empty canvas: a new text card whose side facing the node it comes from sits at
    /// `point`, and the edge to it. `nil` when the node isn't in the canvas.
    @discardableResult
    public mutating func connectToNewCard(
        from id: String, side: CanvasSide, at point: CGPoint, size: CGSize = CanvasNode.textCardSize
    ) -> (node: CanvasNode, edge: CanvasEdge)? {
        guard let source = node(withID: id) else { return nil }
        let start = source.anchor(on: side)
        let (dx, dy) = (point.x - start.x, point.y - start.y)
        let facing: CanvasSide = abs(dx) >= abs(dy) ? (dx >= 0 ? .left : .right) : (dy >= 0 ? .top : .bottom)
        let origin = switch facing {
        case .left: CGPoint(x: point.x, y: point.y - size.height / 2)
        case .right: CGPoint(x: point.x - size.width, y: point.y - size.height / 2)
        case .top: CGPoint(x: point.x - size.width / 2, y: point.y)
        case .bottom: CGPoint(x: point.x - size.width / 2, y: point.y - size.height)
        }
        let card = addNode(.text(""), frame: CGRect(origin: origin, size: size))
        return (card, connect(from: id, side: side, to: card.id, side: facing))
    }

    /// A new group around the nodes, `padding` units out from them. It goes into the file just before the
    /// first of them, so it stacks under them in the spec's order too. `nil` when none of the ids is a node.
    @discardableResult
    public mutating func group(_ ids: Set<String>, padding: CGFloat = 20, label: String? = nil) -> CanvasNode? {
        guard let bounds = frame(of: ids), let first = nodes.firstIndex(where: { ids.contains($0.id) }) else { return nil }
        let group = CanvasNode(
            id: newID(),
            content: .group(label: label, background: nil, backgroundStyle: nil),
            frame: bounds.insetBy(dx: -padding, dy: -padding)
        )
        nodes.insert(group, at: first)
        return group
    }

    /// Copies the nodes and the edges between them, moved by the offset, on top of the others. The copies keep
    /// the keys the app doesn't know. Returns each copy's id by its original's.
    @discardableResult
    public mutating func duplicate(_ ids: Set<String>, offsetX: Int = 0, offsetY: Int = 0) -> [String: String] {
        var maker = IDMaker(canvas: self)
        var copies: [String: String] = [:]
        for node in nodes where ids.contains(node.id) && copies[node.id] == nil {
            var copy = node
            copy.id = maker.make()
            copy.x += offsetX
            copy.y += offsetY
            copies[node.id] = copy.id
            nodes.append(copy)
        }
        for edge in edges {
            guard let from = copies[edge.from.node], let to = copies[edge.to.node] else { continue }
            var copy = edge
            copy.id = maker.make()
            copy.from.node = from
            copy.to.node = to
            edges.append(copy)
        }
        return copies
    }

    // MARK: Removing

    /// Removes the nodes and the edges, and every edge to or from a node that goes.
    public mutating func remove(nodes nodeIDs: Set<String>, edges edgeIDs: Set<String> = []) {
        let removed = Set(drawnIndices(of: nodeIDs))
        nodes = nodes.indices.filter { !removed.contains($0) }.map { nodes[$0] }
        edges.removeAll { edge in
            edgeIDs.contains(edge.id) || nodeIDs.contains(edge.from.node) || nodeIDs.contains(edge.to.node)
        }
    }

    // MARK: Moving and resizing

    /// The nodes that move when these do: the nodes themselves and everything inside the groups among them.
    /// A drag works this out once, as it starts, so cards a group passes over on its way don't join it.
    public func nodesMoving(with ids: Set<String>) -> Set<String> {
        var moving = ids
        for group in nodes where group.isGroup && ids.contains(group.id) {
            moving.formUnion(self.nodes(in: group).map(\.id))
        }
        return moving
    }

    /// Moves the nodes with these ids, and only those: `nodesMoving(with:)` adds what's inside a group.
    public mutating func moveNodes(_ ids: Set<String>, x dx: Int, y dy: Int) {
        guard dx != 0 || dy != 0 else { return }
        for index in drawnIndices(of: ids) {
            nodes[index].x += dx
            nodes[index].y += dy
        }
    }

    /// Makes the nodes wider or taller by these amounts, from their top left corner, for resizing from the
    /// keyboard. They stop at `minimum`.
    public mutating func resizeNodes(_ ids: Set<String>, width dw: Int, height dh: Int, minimum: CGSize = CanvasNode.minimumSize) {
        for index in drawnIndices(of: ids) {
            nodes[index].width = max(nodes[index].width + dw, Int(minimum.width))
            nodes[index].height = max(nodes[index].height + dh, Int(minimum.height))
        }
    }

    public mutating func setFrame(_ frame: CGRect, ofNode id: String) {
        for index in drawnIndices(of: [id]) {
            nodes[index].setFrame(frame)
        }
    }

    // MARK: Content and style

    /// Changes what a node holds: its text, file, page or group settings, or its type.
    public mutating func setContent(_ content: CanvasNode.Content, ofNode id: String) {
        for index in drawnIndices(of: [id]) {
            nodes[index].content = content
        }
    }

    /// Colors the nodes and edges with these ids, or takes their color away with `nil`.
    public mutating func setColor(_ color: CanvasColor?, of ids: Set<String>) {
        for index in drawnIndices(of: ids) {
            nodes[index].color = color
        }
        for index in edges.indices where ids.contains(edges[index].id) {
            edges[index].color = color
        }
    }

    /// An empty or blank label is no label, as in Obsidian.
    public mutating func setLabel(_ label: String?, ofEdge id: String) {
        let label = label.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
        for index in edges.indices where edges[index].id == id {
            edges[index].label = label
        }
    }

    public mutating func setDirection(_ direction: CanvasEdgeDirection, ofEdges ids: Set<String>) {
        for index in edges.indices where ids.contains(edges[index].id) {
            edges[index].direction = direction
        }
    }

    /// The edge with this id, if there is one.
    public func edge(withID id: String) -> CanvasEdge? {
        edges.first { $0.id == id }
    }

    /// The first node with each of these ids, the one the board draws. A node whose id another took first stays
    /// as the file has it, since nobody can see what an edit would do to it.
    private func drawnIndices(of ids: Set<String>) -> [Int] {
        var seen: Set<String> = []
        return nodes.indices.filter { ids.contains(nodes[$0].id) && seen.insert(nodes[$0].id).inserted }
    }

    /// The edges to or from a node, in the file's order.
    public func edges(of id: String) -> [CanvasEdge] {
        edges.filter { $0.from.node == id || $0.to.node == id }
    }
}

/// Makes ids that no node or edge has, nor any id it made before.
private struct IDMaker {
    var taken: Set<String>

    init(canvas: CanvasFile) {
        taken = Set(canvas.nodes.map(\.id) + canvas.edges.map(\.id))
    }

    mutating func make() -> String {
        var generator = SystemRandomNumberGenerator()
        return make(using: &generator)
    }

    mutating func make(using generator: inout some RandomNumberGenerator) -> String {
        while true {
            let number: UInt64 = generator.next()
            let id = String(number, radix: 16)
            let padded = String(repeating: "0", count: 16 - id.count) + id
            if taken.insert(padded).inserted {
                return padded
            }
        }
    }
}
