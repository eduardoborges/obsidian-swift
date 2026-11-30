import CoreGraphics
import Foundation

/// A canvas ready to draw: its nodes in stacking order and every edge's curve, worked out once when the file
/// loads. A view then finds what's on screen at each step of a pan or zoom without redoing the curves.
public struct CanvasScene: Sendable {
    /// An edge whose two nodes are in the canvas, with its line.
    public struct Edge: Identifiable, Sendable {
        public let edge: CanvasEdge
        public let curve: CanvasEdgeCurve
        /// Around the whole line and its arrowheads. A straight line still has an area, so it can be culled
        /// like a card.
        public let bounds: CGRect

        public var id: String { edge.id }
    }

    public let canvas: CanvasFile
    /// Bottom first, as `CanvasFile.nodesInDrawingOrder` stacks them.
    public let nodes: [CanvasNode]
    /// Edges to a node that isn't there are left out, since there's nothing to draw them to.
    public let edges: [Edge]
    /// What Zoom to Fit frames. `nil` for a canvas without nodes.
    public let nodeBounds: CGRect?
    private let nodesByID: [String: CanvasNode]

    public init(_ canvas: CanvasFile) {
        self.canvas = canvas
        nodes = canvas.nodesInDrawingOrder
        nodeBounds = canvas.nodeBounds
        // The first node with an id wins, as in `CanvasFile.node(withID:)`.
        let byID = Dictionary(canvas.nodes.map { ($0.id, $0) }) { first, _ in first }
        nodesByID = byID
        edges = canvas.edges.compactMap { edge in
            guard let from = byID[edge.from.node], let to = byID[edge.to.node] else { return nil }
            let curve = CanvasEdgeCurve(edge: edge, from: from, to: to)
            let reach = CanvasEdgeCurve.arrowheadLength
            return Edge(edge: edge, curve: curve, bounds: curve.bounds.insetBy(dx: -reach, dy: -reach))
        }
    }

    public func node(withID id: String) -> CanvasNode? {
        nodesByID[id]
    }

    /// The nodes that overlap `rect`, bottom first.
    public func nodes(in rect: CGRect) -> [CanvasNode] {
        nodes.filter { $0.frame.intersects(rect) }
    }

    /// The edges whose line passes through `rect`, roughly: their bounds overlap it.
    public func edges(in rect: CGRect) -> [Edge] {
        edges.filter { $0.bounds.intersects(rect) }
    }

    /// The cards that aren't groups, top to bottom and then left to right, the order Tab moves through them.
    public var cardsInReadingOrder: [CanvasNode] {
        nodes.filter { !$0.isGroup }.sorted { a, b in
            a.y != b.y ? a.y < b.y : (a.x != b.x ? a.x < b.x : a.id < b.id)
        }
    }

    /// The topmost card under `point`, or `nil` when the point is on empty canvas or in a group's empty space.
    /// `preferring` names a card drawn above the rest, as a selected one is.
    public func card(at point: CGPoint, preferring preferred: String? = nil) -> CanvasNode? {
        if let preferred, let node = node(withID: preferred), !node.isGroup, node.frame.contains(point) {
            return node
        }
        return nodes.last { !$0.isGroup && $0.frame.contains(point) }
    }
}

extension CanvasEdgeCurve {
    /// How far an arrowhead reaches out from the node's side, and half its width, as Obsidian draws it.
    public static let arrowheadLength: CGFloat = 10.4
    public static let arrowheadHalfWidth: CGFloat = 6.5

    /// The arrowhead at the edge's start: its tip on the side's anchor, then the two corners of its base.
    public var fromArrowhead: [CGPoint] {
        Self.arrowhead(tip: fromAnchor, pointingInto: fromSide)
    }

    /// The arrowhead at the edge's end, tip first.
    public var toArrowhead: [CGPoint] {
        Self.arrowhead(tip: toAnchor, pointingInto: toSide)
    }

    private static func arrowhead(tip: CGPoint, pointingInto side: CanvasSide) -> [CGPoint] {
        // The direction away from the node, out of its side.
        let (dx, dy): (CGFloat, CGFloat) = switch side {
        case .top: (0, -1)
        case .right: (1, 0)
        case .bottom: (0, 1)
        case .left: (-1, 0)
        }
        let base = CGPoint(x: tip.x + dx * arrowheadLength, y: tip.y + dy * arrowheadLength)
        return [
            tip,
            CGPoint(x: base.x - dy * arrowheadHalfWidth, y: base.y + dx * arrowheadHalfWidth),
            CGPoint(x: base.x + dy * arrowheadHalfWidth, y: base.y - dx * arrowheadHalfWidth),
        ]
    }
}
