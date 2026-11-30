import CoreGraphics
import Foundation

// Geometry for drawing and hit testing a canvas, in canvas coordinates: `y` grows downward, as in the file.

extension CanvasNode {
    public var frame: CGRect {
        CGRect(x: x, y: y, width: width, height: height)
    }

    /// The middle of the side, where an edge meets it.
    public func anchor(on side: CanvasSide) -> CGPoint {
        let frame = frame
        return switch side {
        case .top: CGPoint(x: frame.midX, y: frame.minY)
        case .right: CGPoint(x: frame.maxX, y: frame.midY)
        case .bottom: CGPoint(x: frame.midX, y: frame.maxY)
        case .left: CGPoint(x: frame.minX, y: frame.midY)
        }
    }

    /// The side the line between the two centers leaves through. An edge that names no side uses it.
    public func side(facing other: CanvasNode) -> CanvasSide {
        let angle = atan2(other.frame.midY - frame.midY, other.frame.midX - frame.midX)
        // The angle of the diagonal from the center to the bottom-right corner.
        let corner = atan2(Double(height), Double(width))
        return switch angle {
        case _ where angle > -corner && angle <= corner: .right
        case _ where angle > corner && angle <= .pi - corner: .bottom
        case _ where angle > .pi - corner || angle <= -(.pi - corner): .left
        default: .top
        }
    }
}

/// An edge's line as Obsidian draws it: a cubic curve that starts and ends a little out from each node,
/// and a short straight piece or an arrowhead from there to the middle of the node's side.
public struct CanvasEdgeCurve: Equatable, Sendable {
    /// How far the curve's ends stay from the nodes, which leaves room for an arrowhead.
    public static let endGap: CGFloat = 7

    public let fromSide: CanvasSide
    public let toSide: CanvasSide
    /// The middle of each node's side, where an arrowhead's tip goes.
    public let fromAnchor: CGPoint
    public let toAnchor: CGPoint
    public let start: CGPoint
    public let control1: CGPoint
    public let control2: CGPoint
    public let end: CGPoint

    /// `from` and `to` are the edge's nodes.
    public init(edge: CanvasEdge, from: CanvasNode, to: CanvasNode) {
        fromSide = edge.from.side ?? from.side(facing: to)
        toSide = edge.to.side ?? to.side(facing: from)
        fromAnchor = from.anchor(on: fromSide)
        toAnchor = to.anchor(on: toSide)
        start = fromAnchor.moved(Self.endGap, toward: fromSide)
        end = toAnchor.moved(Self.endGap, toward: toSide)
        // Control points stick straight out of each side, further for ends that are further apart.
        let reach = min(max(hypot(end.x - start.x, end.y - start.y) / 2, 70), 150)
        control1 = start.moved(reach, toward: fromSide)
        control2 = end.moved(reach, toward: toSide)
    }

    /// The point a fraction `t` of the way along the curve, from 0 at `start` to 1 at `end`.
    public func point(at t: CGFloat) -> CGPoint {
        let u = 1 - t
        let (a, b, c, d) = (u * u * u, 3 * t * u * u, 3 * t * t * u, t * t * t)
        return CGPoint(
            x: a * start.x + b * control1.x + c * control2.x + d * end.x,
            y: a * start.y + b * control1.y + c * control2.y + d * end.y
        )
    }

    /// Where the label goes, as in Obsidian.
    public var midpoint: CGPoint {
        point(at: 0.5)
    }

    /// The smallest rectangle around the whole line, anchors included.
    public var bounds: CGRect {
        var points = [fromAnchor, toAnchor, start, end]
        for t in Self.turningPoints(start.x, control1.x, control2.x, end.x)
            + Self.turningPoints(start.y, control1.y, control2.y, end.y) {
            points.append(point(at: t))
        }
        let xs = points.map(\.x), ys = points.map(\.y)
        return CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
    }

    /// How far the point is from the line, measured along 64 straight pieces of the curve.
    public func distance(to point: CGPoint) -> CGFloat {
        let samples = 64
        var polyline = [fromAnchor]
        polyline += (0...samples).map { self.point(at: CGFloat($0) / CGFloat(samples)) }
        polyline.append(toAnchor)
        return zip(polyline, polyline.dropFirst())
            .map { point.distance(toSegmentFrom: $0, to: $1) }
            .min()!
    }

    /// Where the curve turns back along one axis: the roots of its derivative between 0 and 1.
    private static func turningPoints(_ p0: CGFloat, _ p1: CGFloat, _ p2: CGFloat, _ p3: CGFloat) -> [CGFloat] {
        // The derivative over 3 is a t² + b t + c.
        let a = -p0 + 3 * p1 - 3 * p2 + p3
        let b = 2 * (p0 - 2 * p1 + p2)
        let c = p1 - p0
        let roots: [CGFloat]
        if abs(a) < 1e-9 {
            roots = abs(b) < 1e-9 ? [] : [-c / b]
        } else {
            let discriminant = b * b - 4 * a * c
            guard discriminant >= 0 else { return [] }
            let root = discriminant.squareRoot()
            roots = [(-b + root) / (2 * a), (-b - root) / (2 * a)]
        }
        return roots.filter { $0 > 0 && $0 < 1 }
    }
}

extension CanvasFile {
    /// `nil` when one of the edge's nodes isn't in the canvas.
    public func curve(for edge: CanvasEdge) -> CanvasEdgeCurve? {
        guard let from = node(withID: edge.from.node), let to = node(withID: edge.to.node) else { return nil }
        return CanvasEdgeCurve(edge: edge, from: from, to: to)
    }

    /// The innermost group whose frame holds the whole node: the smallest one, or the topmost of two the
    /// same size. Obsidian decides what's in a group the same way, by position alone.
    public func group(containing node: CanvasNode) -> CanvasNode? {
        let frame = node.frame
        var innermost: CanvasNode?
        for group in nodes where group.isGroup && group.id != node.id && group.frame.contains(frame) {
            if innermost.map({ group.frame.area <= $0.frame.area }) ?? true {
                innermost = group
            }
        }
        return innermost
    }

    /// The nodes inside the group, nested groups and their nodes included. They move with it.
    public func nodes(in group: CanvasNode) -> [CanvasNode] {
        nodes.filter { $0.id != group.id && group.frame.contains($0.frame) }
    }

    /// The rectangle around the nodes alone, which Zoom to Fit frames, as in Obsidian. An edge that curves
    /// out past the nodes can end up partly outside it. `nil` for a canvas without nodes.
    public var nodeBounds: CGRect? {
        let frames = nodes.map(\.frame)
        return frames.dropFirst().reduce(frames.first) { $0?.union($1) }
    }

    /// The rectangle around every node and edge, everything a view draws. `nil` for an empty canvas.
    public var bounds: CGRect? {
        let nodesByID = nodesByID
        let frames = nodes.map(\.frame) + edges.compactMap { edge in
            guard let from = nodesByID[edge.from.node], let to = nodesByID[edge.to.node] else { return nil }
            return CanvasEdgeCurve(edge: edge, from: from, to: to).bounds
        }
        return frames.dropFirst().reduce(frames.first) { $0?.union($1) }
    }

    /// The nodes bottom first, as Obsidian stacks them: groups under every other node, a larger group under
    /// a smaller one, and the rest in the file's order. The spec stacks nodes in the file's order, but
    /// Obsidian sets a group's z-index to minus its area, and older versions list a group after its cards.
    public var nodesInDrawingOrder: [CanvasNode] {
        stacked { _ in true }
    }

    /// The nodes that overlap the rectangle, bottom first, so a view can draw only what shows.
    public func nodes(intersecting rect: CGRect) -> [CanvasNode] {
        stacked { $0.frame.intersects(rect) }
    }

    /// The topmost node under the point. Groups count, so a point in a group's empty space finds the group.
    public func node(at point: CGPoint) -> CanvasNode? {
        nodes.indices
            .filter { nodes[$0].frame.contains(point) }
            .max { stackingKey(of: $0) < stackingKey(of: $1) }
            .map { nodes[$0] }
    }

    /// The edge whose line passes closest to the point, if one passes within `tolerance`.
    public func edge(at point: CGPoint, tolerance: CGFloat) -> CanvasEdge? {
        let nodesByID = nodesByID
        var closest: (edge: CanvasEdge, distance: CGFloat)?
        for edge in edges {
            guard let from = nodesByID[edge.from.node], let to = nodesByID[edge.to.node] else { continue }
            let curve = CanvasEdgeCurve(edge: edge, from: from, to: to)
            // A quick check against the line's bounds skips the edges far away.
            guard curve.bounds.insetBy(dx: -tolerance, dy: -tolerance).contains(point) else { continue }
            let distance = curve.distance(to: point)
            if distance <= tolerance, distance <= closest?.distance ?? .infinity {
                closest = (edge, distance)
            }
        }
        return closest?.edge
    }

    /// The nodes that pass the test, bottom first.
    private func stacked(where isIncluded: (CanvasNode) -> Bool) -> [CanvasNode] {
        nodes.indices
            .filter { isIncluded(nodes[$0]) }
            .sorted { stackingKey(of: $0) < stackingKey(of: $1) }
            .map { nodes[$0] }
    }

    /// A node with a higher key is drawn on top. Two groups the same size stack in the file's order.
    private func stackingKey(of index: Int) -> (Int, CGFloat, Int) {
        let node = nodes[index]
        return node.isGroup ? (0, -node.frame.area, index) : (1, 0, index)
    }

    /// The first node with each id, as `node(withID:)` finds it.
    private var nodesByID: [String: CanvasNode] {
        Dictionary(nodes.map { ($0.id, $0) }) { first, _ in first }
    }
}

private extension CGRect {
    var area: CGFloat { width * height }
}

private extension CGPoint {
    func moved(_ distance: CGFloat, toward side: CanvasSide) -> CGPoint {
        switch side {
        case .top: CGPoint(x: x, y: y - distance)
        case .right: CGPoint(x: x + distance, y: y)
        case .bottom: CGPoint(x: x, y: y + distance)
        case .left: CGPoint(x: x - distance, y: y)
        }
    }

    func distance(toSegmentFrom a: CGPoint, to b: CGPoint) -> CGFloat {
        let (dx, dy) = (b.x - a.x, b.y - a.y)
        let lengthSquared = dx * dx + dy * dy
        let t = lengthSquared == 0 ? 0 : min(max(((x - a.x) * dx + (y - a.y) * dy) / lengthSquared, 0), 1)
        return hypot(x - (a.x + t * dx), y - (a.y + t * dy))
    }
}
