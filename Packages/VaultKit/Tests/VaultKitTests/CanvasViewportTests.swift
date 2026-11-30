import CoreGraphics
import Foundation
import Testing
@testable import VaultKit

@Suite struct CanvasViewportTests {
    private let size = CGSize(width: 800, height: 600)

    private func expectClose(_ a: CGPoint, _ b: CGPoint, sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(abs(a.x - b.x) < 1e-9 && abs(a.y - b.y) < 1e-9, "\(a) is not \(b)", sourceLocation: sourceLocation)
    }

    @Test func putsTheCenterInTheMiddleOfTheView() {
        let viewport = CanvasViewport(center: CGPoint(x: 100, y: -50), zoom: 2)
        #expect(viewport.viewPoint(CGPoint(x: 100, y: -50), in: size) == CGPoint(x: 400, y: 300))
        #expect(viewport.viewPoint(CGPoint(x: 110, y: -40), in: size) == CGPoint(x: 420, y: 320))
        #expect(viewport.canvasPoint(CGPoint(x: 0, y: 0), in: size) == CGPoint(x: -100, y: -200))
        #expect(viewport.viewRect(CGRect(x: 100, y: -50, width: 30, height: 10), in: size) == CGRect(x: 400, y: 300, width: 60, height: 20))
    }

    @Test(arguments: [0.1, 0.37, 1, 2.5, 4])
    func convertsPointsBothWays(zoom: CGFloat) {
        let viewport = CanvasViewport(center: CGPoint(x: -1234.5, y: 987), zoom: zoom)
        for point in [CGPoint(x: 0, y: 0), CGPoint(x: 17, y: 590), CGPoint(x: 800, y: -3)] {
            expectClose(viewport.viewPoint(viewport.canvasPoint(point, in: size), in: size), point)
        }
    }

    @Test func showsTheCanvasAroundTheCenter() {
        let viewport = CanvasViewport(center: CGPoint(x: 0, y: 0), zoom: 0.5)
        #expect(viewport.visibleRect(in: size) == CGRect(x: -800, y: -600, width: 1600, height: 1200))
        // 100 points of margin are 200 canvas units at half size.
        #expect(viewport.visibleRect(in: size, margin: 100) == CGRect(x: -1000, y: -800, width: 2000, height: 1600))
    }

    @Test func pansWithThePointer() {
        var viewport = CanvasViewport(center: .zero, zoom: 2)
        let under = viewport.canvasPoint(CGPoint(x: 100, y: 100), in: size)
        viewport.pan(by: CGSize(width: 30, height: -20))
        #expect(viewport.center == CGPoint(x: -15, y: 10))
        expectClose(viewport.viewPoint(under, in: size), CGPoint(x: 130, y: 80))
    }

    @Test func zoomsAroundThePointUnderThePointer() {
        var viewport = CanvasViewport(center: CGPoint(x: 40, y: 40), zoom: 1)
        let pointer = CGPoint(x: 650, y: 120)
        let under = viewport.canvasPoint(pointer, in: size)
        viewport.zoom(by: 2.5, keeping: pointer, in: size)
        #expect(viewport.zoom == 2.5)
        expectClose(viewport.viewPoint(under, in: size), pointer)

        viewport.zoom(to: 0.2, keeping: pointer, in: size)
        expectClose(viewport.viewPoint(under, in: size), pointer)
    }

    @Test func keepsTheZoomInItsRange() {
        #expect(CanvasViewport(zoom: 0.01).zoom == CanvasViewport.minimumZoom)
        #expect(CanvasViewport(zoom: 50).zoom == CanvasViewport.maximumZoom)
        #expect(CanvasViewport(zoom: .nan).zoom == 1)
        #expect(CanvasViewport(zoom: .infinity).zoom == 1)

        var viewport = CanvasViewport(center: .zero, zoom: 3)
        let pointer = CGPoint(x: 10, y: 10)
        let under = viewport.canvasPoint(pointer, in: size)
        viewport.zoom(by: 10, keeping: pointer, in: size)
        #expect(viewport.zoom == CanvasViewport.maximumZoom)
        // The point stays put even when the zoom stops short of what was asked.
        expectClose(viewport.viewPoint(under, in: size), pointer)
    }

    @Test func stepsThroughTheZoomLevels() {
        var viewport = CanvasViewport(zoom: 1)
        var levels: [CGFloat] = []
        while viewport.zoom < CanvasViewport.maximumZoom {
            viewport = CanvasViewport(zoom: viewport.zoomLevelAbove)
            levels.append(viewport.zoom)
        }
        #expect(levels == [1.25, 1.5, 2, 3, 4])
        #expect(viewport.zoomLevelAbove == CanvasViewport.maximumZoom)

        // A zoom between two levels goes to the nearest one in that direction.
        #expect(CanvasViewport(zoom: 0.7).zoomLevelAbove == 0.8)
        #expect(CanvasViewport(zoom: 0.7).zoomLevelBelow == 0.67)
        #expect(CanvasViewport(zoom: 0.5).zoomLevelBelow == 0.33)
        #expect(CanvasViewport(zoom: 0.1).zoomLevelBelow == CanvasViewport.minimumZoom)
    }

    @Test func fitsARectangleWithPadding() {
        let rect = CGRect(x: -460, y: -300, width: 1560, height: 780)
        let viewport = CanvasViewport.fitting(rect, in: size, padding: 40)
        // 720 points across for 1560 units is the tighter of the two sides.
        #expect(abs(viewport.zoom - 720 / 1560) < 1e-12)
        #expect(viewport.center == CGPoint(x: 320, y: 90))
        let shown = viewport.viewRect(rect, in: size)
        #expect(abs(shown.minX - 40) < 1e-9 && abs(shown.maxX - 760) < 1e-9)
        #expect(shown.minY > 40 && shown.maxY < 560)
    }

    @Test func fitsASmallCardAtNoMoreThanFullSize() {
        let card = CGRect(x: 0, y: 0, width: 250, height: 140)
        #expect(CanvasViewport.fitting(card, in: size, padding: 40).zoom == 1)
        #expect(CanvasViewport.fitting(card, in: size, padding: 40, maximumZoom: 2).zoom == 2)
        // A rectangle with no size, as a canvas of one empty-sized node, still gets a viewport.
        let point = CanvasViewport.fitting(CGRect(x: 5, y: 5, width: 0, height: 0), in: size, padding: 40)
        #expect(point.zoom == 1)
        #expect(point.center == CGPoint(x: 5, y: 5))
        // A view smaller than its padding doesn't flip the zoom negative.
        #expect(CanvasViewport.fitting(card, in: CGSize(width: 50, height: 50), padding: 40).zoom == CanvasViewport.minimumZoom)
    }

    @Test func fitsABoardFifteenTimesWiderThanTheView() {
        // Obsidian zooms out to 6.25%, which fits a board this wide with room to spare.
        let board = CGRect(x: 0, y: 0, width: 15_000, height: 6_000)
        let view = CGSize(width: 1200, height: 800)
        let viewport = CanvasViewport.fitting(board, in: view, padding: 48)
        #expect(abs(viewport.zoom - 1104 / 15_000) < 1e-12)
        #expect(viewport.visibleRect(in: view).contains(board))
        #expect(CanvasViewport.minimumZoom == 0.0625)
        #expect(CanvasViewport.zoomLevels.first == CanvasViewport.minimumZoom)
    }

    @Test func revealsARectangleByMovingAsLittleAsPossible() {
        let viewport = CanvasViewport(center: .zero, zoom: 1)
        // Already in view: nothing moves.
        #expect(viewport.revealing(CGRect(x: -100, y: -100, width: 200, height: 100), in: size, padding: 20) == viewport)
        // Off to the right: moves just far enough to show it 20 points in from the edge.
        let right = viewport.revealing(CGRect(x: 500, y: 0, width: 100, height: 50), in: size, padding: 20)
        #expect(right.center == CGPoint(x: 220, y: 0))
        #expect(right.zoom == 1)
        // Taller than the view: centered on that axis.
        let tall = viewport.revealing(CGRect(x: 0, y: 1000, width: 100, height: 2000), in: size, padding: 20)
        #expect(tall.center == CGPoint(x: 0, y: 2000))
    }

    @Test func animatesBetweenViewports() {
        let start = CanvasViewport(center: .zero, zoom: 0.5)
        let end = CanvasViewport(center: CGPoint(x: 100, y: -100), zoom: 2)
        #expect(start.interpolated(to: end, progress: 0) == start)
        #expect(start.interpolated(to: end, progress: 1) == end)
        let middle = start.interpolated(to: end, progress: 0.5)
        #expect(middle.center == CGPoint(x: 50, y: -50))
        // Halfway between ½ and 2 in steps that feel even is 1.
        #expect(abs(middle.zoom - 1) < 1e-12)
    }

    @Test func drawsCardsAsShapesWhenZoomedFarOutOrCrowded() {
        #expect(CanvasViewport(zoom: 1).showsCardContent(visibleCards: 10))
        #expect(CanvasViewport(zoom: CanvasViewport.contentZoomThreshold).showsCardContent(visibleCards: 10))
        #expect(!CanvasViewport(zoom: 0.25).showsCardContent(visibleCards: 10))
        #expect(!CanvasViewport(zoom: 1).showsCardContent(visibleCards: CanvasViewport.maximumCardsWithContent + 1))
    }
}

@Suite struct CanvasSceneTests {
    private func card(_ id: String, _ x: Int, _ y: Int, _ width: Int = 100, _ height: Int = 100) -> CanvasNode {
        CanvasNode(id: id, content: .text(id), x: x, y: y, width: width, height: height)
    }

    private func group(_ id: String, _ x: Int, _ y: Int, _ width: Int, _ height: Int) -> CanvasNode {
        CanvasNode(id: id, content: .group(label: id, background: nil, backgroundStyle: nil), x: x, y: y, width: width, height: height)
    }

    private func edge(_ id: String, _ from: String, _ to: String, fromSide: CanvasSide? = nil, toSide: CanvasSide? = nil) -> CanvasEdge {
        CanvasEdge(id: id, from: .init(node: from, side: fromSide, shape: .none), to: .init(node: to, side: toSide, shape: .arrow))
    }

    @Test func findsTheNodesAndEdgesOnScreenInStackingOrder() {
        let canvas = CanvasFile(
            nodes: [card("a", 0, 0), group("g", -50, -50, 600, 300), card("b", 300, 0), card("far", 5000, 5000)],
            edges: [edge("ab", "a", "b"), edge("to-far", "b", "far"), edge("missing", "a", "nope")]
        )
        let scene = CanvasScene(canvas)
        #expect(scene.nodes.map(\.id) == ["g", "a", "b", "far"])
        #expect(scene.edges.map(\.id) == ["ab", "to-far"])
        #expect(scene.nodeBounds == CGRect(x: -50, y: -50, width: 5150, height: 5150))

        let screen = CGRect(x: 0, y: 0, width: 800, height: 600)
        #expect(scene.nodes(in: screen).map(\.id) == ["g", "a", "b"])
        // The long edge to the far card starts on screen, so it's drawn.
        #expect(scene.edges(in: screen).map(\.id) == ["ab", "to-far"])
        #expect(scene.edges(in: CGRect(x: 2000, y: -3000, width: 100, height: 100)).isEmpty)
        #expect(scene.node(withID: "b")?.x == 300)
        #expect(scene.node(withID: "nope") == nil)
    }

    @Test func keepsTheFirstNodeWithAnID() {
        let scene = CanvasScene(CanvasFile(nodes: [card("same", 0, 0), card("same", 500, 0)]))
        #expect(scene.node(withID: "same")?.x == 0)
    }

    @Test func findsTheCardUnderAPoint() {
        let scene = CanvasScene(CanvasFile(nodes: [group("g", 0, 0, 400, 400), card("a", 10, 10), card("b", 50, 50)]))
        #expect(scene.card(at: CGPoint(x: 60, y: 60))?.id == "b")
        #expect(scene.card(at: CGPoint(x: 20, y: 20))?.id == "a")
        // A group's empty space isn't a card.
        #expect(scene.card(at: CGPoint(x: 300, y: 300)) == nil)
        // A selected card is drawn on top, so it takes the click where it overlaps another.
        #expect(scene.card(at: CGPoint(x: 60, y: 60), preferring: "a")?.id == "a")
        #expect(scene.card(at: CGPoint(x: 140, y: 140), preferring: "a")?.id == "b")
    }

    @Test func ordersCardsForTab() {
        let scene = CanvasScene(CanvasFile(nodes: [card("low", 0, 300), group("g", 0, 0, 10, 10), card("right", 400, 0), card("left", -200, 0)]))
        #expect(scene.cardsInReadingOrder.map(\.id) == ["left", "right", "low"])
    }

    @Test func pointsArrowheadsIntoTheirNodes() {
        let curve = CanvasEdgeCurve(
            edge: edge("e", "a", "b", fromSide: .right, toSide: .top),
            from: card("a", 0, 0),
            to: card("b", 300, 300)
        )
        func expectPoints(_ points: [CGPoint], _ expected: [CGPoint], sourceLocation: SourceLocation = #_sourceLocation) {
            #expect(points.count == expected.count, sourceLocation: sourceLocation)
            for (point, other) in zip(points, expected) {
                #expect(abs(point.x - other.x) < 1e-9 && abs(point.y - other.y) < 1e-9, "\(points)", sourceLocation: sourceLocation)
            }
        }
        // At the start, the tip touches the right side and the base sits 10.4 out from it.
        expectPoints(curve.fromArrowhead, [CGPoint(x: 100, y: 50), CGPoint(x: 110.4, y: 56.5), CGPoint(x: 110.4, y: 43.5)])
        expectPoints(curve.toArrowhead, [CGPoint(x: 350, y: 300), CGPoint(x: 356.5, y: 289.6), CGPoint(x: 343.5, y: 289.6)])
    }

    @Test func cullsALargeBoard() {
        // 100 by 100 cards in a grid, each joined to the next one in its row.
        var nodes: [CanvasNode] = []
        var edges: [CanvasEdge] = []
        for row in 0..<100 {
            for column in 0..<100 {
                nodes.append(card("\(row)-\(column)", column * 300, row * 200, 250, 150))
                if column > 0 {
                    edges.append(edge("\(row)-\(column)", "\(row)-\(column - 1)", "\(row)-\(column)", fromSide: .right, toSide: .left))
                }
            }
        }
        let scene = CanvasScene(CanvasFile(nodes: nodes, edges: edges))
        let viewport = CanvasViewport(center: CGPoint(x: 15_000, y: 10_000), zoom: 1)
        let visible = viewport.visibleRect(in: CGSize(width: 1240, height: 800))
        let cards = scene.nodes(in: visible)
        // Five columns and four rows show, and the edge into each of those 20 cards.
        #expect(cards.count == 20)
        #expect(scene.edges(in: visible).count == 20)
        #expect(viewport.showsCardContent(visibleCards: cards.count))
    }
}
