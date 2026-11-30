import CoreGraphics
import Foundation
import Testing
@testable import VaultKit

@Suite struct CanvasGeometryTests {
    private func card(_ id: String, _ x: Int, _ y: Int, _ width: Int = 100, _ height: Int = 100) -> CanvasNode {
        CanvasNode(id: id, content: .text(id), x: x, y: y, width: width, height: height)
    }

    private func group(_ id: String, _ x: Int, _ y: Int, _ width: Int, _ height: Int) -> CanvasNode {
        CanvasNode(id: id, content: .group(label: id, background: nil, backgroundStyle: nil), x: x, y: y, width: width, height: height)
    }

    private func edge(_ id: String, _ from: String, _ fromSide: CanvasSide?, _ to: String, _ toSide: CanvasSide?) -> CanvasEdge {
        CanvasEdge(id: id, from: .init(node: from, side: fromSide, shape: .none), to: .init(node: to, side: toSide, shape: .arrow))
    }

    @Test func placesAnchorsInTheMiddleOfEachSide() {
        let node = card("a", -50, 20, 200, 80)
        #expect(node.frame == CGRect(x: -50, y: 20, width: 200, height: 80))
        #expect(node.anchor(on: .top) == CGPoint(x: 50, y: 20))
        #expect(node.anchor(on: .right) == CGPoint(x: 150, y: 60))
        #expect(node.anchor(on: .bottom) == CGPoint(x: 50, y: 100))
        #expect(node.anchor(on: .left) == CGPoint(x: -50, y: 60))
    }

    @Test func picksTheSideThatFacesAnotherNode() {
        let wide = card("a", 0, 0, 200, 100)
        #expect(wide.side(facing: card("b", 400, 0)) == .right)
        #expect(wide.side(facing: card("b", -400, 0)) == .left)
        #expect(wide.side(facing: card("b", 50, 300)) == .bottom)
        #expect(wide.side(facing: card("b", 50, -300)) == .top)
        // 45° down and to the right is past the wide node's diagonal, so the bottom side faces it.
        #expect(wide.side(facing: card("b", 150, 100)) == .bottom)
        #expect(card("tall", 0, 0, 100, 200).side(facing: card("b", 100, 150)) == .right)
    }

    @Test func curvesBetweenTheSidesItNames() {
        let curve = CanvasEdgeCurve(edge: edge("e", "a", .right, "b", .left), from: card("a", 0, 0), to: card("b", 300, 0))
        #expect(curve.fromAnchor == CGPoint(x: 100, y: 50))
        #expect(curve.start == CGPoint(x: 107, y: 50))
        #expect(curve.end == CGPoint(x: 293, y: 50))
        #expect(curve.toAnchor == CGPoint(x: 300, y: 50))
        // Half of the 186 points between the ends.
        #expect(curve.control1 == CGPoint(x: 200, y: 50))
        #expect(curve.control2 == CGPoint(x: 200, y: 50))
        #expect(curve.midpoint == CGPoint(x: 200, y: 50))
        #expect(curve.point(at: 0) == curve.start)
        #expect(curve.point(at: 1) == curve.end)
    }

    @Test func keepsControlPointsBetween70And150PointsOut() {
        let near = CanvasEdgeCurve(edge: edge("e", "a", .bottom, "b", .top), from: card("a", 0, 0), to: card("b", 0, 150))
        #expect(near.control1 == CGPoint(x: 50, y: 107 + 70))
        #expect(near.control2 == CGPoint(x: 50, y: 143 - 70))

        let far = CanvasEdgeCurve(edge: edge("e", "a", .top, "b", .left), from: card("a", 0, 0), to: card("b", 1000, 1000))
        #expect(far.control1 == CGPoint(x: 50, y: -7 - 150))
        #expect(far.control2 == CGPoint(x: 993 - 150, y: 1050))
    }

    @Test func usesTheFacingSidesWhenTheEdgeNamesNone() {
        let curve = CanvasEdgeCurve(edge: edge("e", "a", nil, "b", .top), from: card("a", 0, 0), to: card("b", 0, 400))
        #expect(curve.fromSide == .bottom)
        #expect(curve.toSide == .top)
        let reversed = CanvasEdgeCurve(edge: edge("e", "a", nil, "b", nil), from: card("a", 0, 0), to: card("b", -400, 0))
        #expect(reversed.fromSide == .left)
        #expect(reversed.toSide == .right)
    }

    @Test func boundsTakeInWhereTheCurveBulges() {
        // Both ends leave downward, so the curve dips below the nodes.
        let curve = CanvasEdgeCurve(edge: edge("e", "a", .bottom, "b", .bottom), from: card("a", 0, 0), to: card("b", 300, 0))
        let bounds = curve.bounds
        #expect(bounds.minX == 50 && bounds.maxX == 350)
        #expect(bounds.minY == 100)
        #expect(abs(bounds.maxY - 219.5) < 0.001)
        #expect(curve.distance(to: CGPoint(x: 200, y: 219.5)) < 0.01)
        #expect(abs(curve.distance(to: CGPoint(x: 200, y: 239.5)) - 20) < 0.01)
    }

    @Test func findsTheInnermostGroup() {
        let outer = group("outer", 0, 0, 1000, 1000)
        let inner = group("inner", 100, 100, 400, 400)
        let canvas = CanvasFile(nodes: [outer, inner, card("in", 150, 150), card("edge", 400, 400), card("across", 450, 150), card("out", 2000, 0)])
        #expect(canvas.group(containing: canvas.nodes[2])?.id == "inner")
        // Touching the group's border still counts as inside.
        #expect(canvas.group(containing: canvas.nodes[3])?.id == "inner")
        #expect(canvas.group(containing: canvas.nodes[4])?.id == "outer")
        #expect(canvas.group(containing: canvas.nodes[5]) == nil)
        #expect(canvas.group(containing: inner)?.id == "outer")
        #expect(canvas.group(containing: outer) == nil)
        #expect(canvas.nodes(in: outer).map(\.id) == ["inner", "in", "edge", "across"])
        #expect(canvas.nodes(in: inner).map(\.id) == ["in", "edge"])
    }

    @Test func prefersTheTopmostOfTwoGroupsTheSameSize() {
        let canvas = CanvasFile(nodes: [group("below", 0, 0, 500, 500), group("above", 0, 0, 500, 500), card("a", 10, 10)])
        #expect(canvas.group(containing: canvas.nodes[2])?.id == "above")
        #expect(canvas.group(containing: canvas.nodes[0])?.id == "above")
    }

    @Test func boundsCoverNodesAndEdges() throws {
        #expect(CanvasFile().bounds == nil)
        var canvas = CanvasFile(nodes: [card("a", -100, -50), card("b", 300, 0)])
        #expect(canvas.bounds == CGRect(x: -100, y: -50, width: 500, height: 150))
        canvas.edges = [edge("e", "a", .bottom, "b", .bottom), edge("gone", "a", .top, "missing", .top)]
        let bounds = try #require(canvas.bounds)
        #expect(bounds.minY == -50)
        // The curve's lowest point, well below the nodes.
        #expect(abs(bounds.maxY - 197.569) < 0.001)
        #expect(canvas.nodeBounds == CGRect(x: -100, y: -50, width: 500, height: 150))
        #expect(CanvasFile().nodeBounds == nil)
        #expect(canvas.curve(for: canvas.edges[1]) == nil)
    }

    @Test func hitTestsTheTopmostNode() {
        let canvas = CanvasFile(nodes: [group("g", 0, 0, 600, 600), card("below", 100, 100, 200, 200), card("above", 200, 200, 200, 200)])
        #expect(canvas.node(at: CGPoint(x: 250, y: 250))?.id == "above")
        #expect(canvas.node(at: CGPoint(x: 150, y: 150))?.id == "below")
        #expect(canvas.node(at: CGPoint(x: 550, y: 50))?.id == "g")
        #expect(canvas.node(at: CGPoint(x: 700, y: 50)) == nil)
        #expect(canvas.nodes(intersecting: CGRect(x: 350, y: 350, width: 10, height: 10)).map(\.id) == ["g", "above"])
    }

    @Test func stacksGroupsUnderCardsAndSmallerGroupsAboveLargerOnes() {
        // Older versions of Obsidian list a group after the cards inside it.
        let canvas = CanvasFile(nodes: [
            card("in", 10, 10, 50, 50), group("inner", 0, 0, 100, 100), card("out", 500, 0),
            group("outer", -50, -50, 400, 400), group("twin", -50, -50, 400, 400),
        ])
        #expect(canvas.nodesInDrawingOrder.map(\.id) == ["outer", "twin", "inner", "in", "out"])
        #expect(canvas.node(at: CGPoint(x: 35, y: 35))?.id == "in")
        #expect(canvas.node(at: CGPoint(x: 80, y: 80))?.id == "inner")
        #expect(canvas.node(at: CGPoint(x: 200, y: 200))?.id == "twin")
        #expect(canvas.nodes(intersecting: CGRect(x: 0, y: 0, width: 20, height: 20)).map(\.id) == ["outer", "twin", "inner", "in"])
        // The file's order doesn't change.
        #expect(canvas.nodes.map(\.id) == ["in", "inner", "out", "outer", "twin"])
    }

    @Test func hitTestsTheClosestEdge() {
        var canvas = CanvasFile(nodes: [card("a", 0, 0), card("b", 300, 0), card("c", 300, 40)])
        canvas.edges = [edge("ab", "a", .right, "b", .left), edge("ac", "a", .right, "c", .left), edge("gone", "a", .right, "x", .left)]
        #expect(canvas.edge(at: CGPoint(x: 200, y: 52), tolerance: 6)?.id == "ab")
        #expect(canvas.edge(at: CGPoint(x: 290, y: 88), tolerance: 6)?.id == "ac")
        #expect(canvas.edge(at: CGPoint(x: 200, y: 20), tolerance: 6) == nil)
        // The short straight piece next to a node counts as part of the line.
        #expect(canvas.edge(at: CGPoint(x: 103, y: 50), tolerance: 1) != nil)
    }
}
