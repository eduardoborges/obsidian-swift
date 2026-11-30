import CoreGraphics
import Foundation
import Testing
@testable import VaultKit

@Suite struct CanvasThumbnailTests {
    private func scene(_ json: String) throws -> CanvasScene {
        CanvasScene(try CanvasFile(parsing: json))
    }

    private func expectClose(_ a: CGRect, _ b: CGRect, sourceLocation: SourceLocation = #_sourceLocation) {
        let close = [a.minX - b.minX, a.minY - b.minY, a.width - b.width, a.height - b.height].allSatisfy { abs($0) < 1e-9 }
        #expect(close, "\(a) is not \(b)", sourceLocation: sourceLocation)
    }

    @Test func fitsAWideCanvasToTheWidth() {
        let content = CGRect(x: -500, y: -100, width: 2000, height: 500)
        // The 668 points between the padding take 2000 units, so the 500 units of height take 167.
        #expect(CanvasThumbnail.height(for: content, width: 700) == 199)
        let thumbnail = CanvasThumbnail(content: content, size: CGSize(width: 700, height: 199))
        #expect(abs(thumbnail.scale - 0.334) < 1e-9)
        expectClose(thumbnail.rect(content), CGRect(x: 16, y: 16, width: 668, height: 167))
    }

    @Test func shrinksATallCanvasToTheMaximumHeightAndCentersIt() {
        let content = CGRect(x: 0, y: 0, width: 400, height: 3000)
        #expect(CanvasThumbnail.height(for: content, width: 700) == CanvasThumbnail.maximumHeight)
        let thumbnail = CanvasThumbnail(content: content, size: CGSize(width: 700, height: 400))
        #expect(abs(thumbnail.scale - 368.0 / 3000) < 1e-12)
        expectClose(thumbnail.rect(content), CGRect(x: 350 - 400 * 368.0 / 3000 / 2, y: 16, width: 400 * 368.0 / 3000, height: 368))
    }

    @Test func drawsASmallCanvasAtItsOwnSize() {
        let content = CGRect(x: 100, y: 100, width: 250, height: 140)
        #expect(CanvasThumbnail.height(for: content, width: 700) == 172)
        let thumbnail = CanvasThumbnail(content: content, size: CGSize(width: 700, height: 172))
        #expect(thumbnail.scale == 1)
        #expect(thumbnail.rect(content) == CGRect(x: 225, y: 16, width: 250, height: 140))
    }

    @Test func givesAFlatCanvasTheMinimumHeight() {
        #expect(CanvasThumbnail.height(for: CGRect(x: 0, y: 0, width: 5000, height: 50), width: 700) == CanvasThumbnail.minimumHeight)
        // A straight line across has no height at all.
        #expect(CanvasThumbnail.height(for: CGRect(x: 0, y: 0, width: 100, height: 0), width: 700) == CanvasThumbnail.minimumHeight)
    }

    @Test func drawsNothingInABoxWithoutRoom() {
        let thumbnail = CanvasThumbnail(content: CGRect(x: 0, y: 0, width: 100, height: 100), size: CGSize(width: 20, height: 20))
        #expect(thumbnail.scale == 0)
    }

    @Test func mapsCanvasUnitsThroughItsTransform() {
        let content = CGRect(x: -460, y: -300, width: 1560, height: 780)
        let thumbnail = CanvasThumbnail(content: content, size: CGSize(width: 600, height: 300))
        for point in [CGPoint(x: -460, y: -300), CGPoint(x: 0, y: 0), CGPoint(x: 1100, y: 480)] {
            let mapped = point.applying(thumbnail.transform)
            let expected = thumbnail.point(point)
            #expect(abs(mapped.x - expected.x) < 1e-9 && abs(mapped.y - expected.y) < 1e-9)
        }
    }

    @Test func boundsHoldEveryNodeAndEdge() throws {
        let scene = try scene("""
        {"nodes":[
            {"id":"a","type":"text","text":"A","x":0,"y":0,"width":100,"height":50},
            {"id":"b","type":"text","text":"B","x":300,"y":0,"width":100,"height":50}
        ],"edges":[
            {"id":"e","fromNode":"a","fromSide":"top","toNode":"b","toSide":"top"}
        ]}
        """)
        let bounds = try #require(scene.bounds)
        // The edge leaves both cards upward and curves 119.5 units above them, with room for an arrowhead.
        #expect(abs(bounds.minY - (-119.5 - CanvasEdgeCurve.arrowheadLength)) < 1e-9)
        #expect(bounds.minX == 0 && bounds.maxX == 400 && bounds.maxY == 50)
    }

    @Test func anEmptyCanvasHasNoBounds() throws {
        #expect(try scene(#"{"nodes":[],"edges":[]}"#).bounds == nil)
        // An edge between nodes that aren't there draws nothing.
        #expect(try scene(#"{"edges":[{"id":"e","fromNode":"x","toNode":"y"}]}"#).bounds == nil)
    }

    /// Obsidian sizes only image embeds, so the embed of a canvas keeps its own size.
    @Test func aCanvasEmbedTakesNoSizeFromItsLink() {
        #expect(Embed(WikiLink(inner: "Plan.canvas|400", isEmbed: true)).size == nil)
        #expect(Embed(WikiLink(inner: "Plan.canvas|400x300", isEmbed: true)).size == nil)
    }
}
