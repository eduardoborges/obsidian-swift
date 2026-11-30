import CoreGraphics
import Foundation
import Testing
@testable import VaultKit

@Suite struct CanvasImageExportTests {
    @Test func exportsTheWholeCanvasWithAMargin() throws {
        let export = try #require(CanvasImageExport.wholeCanvas(drawn: CGRect(x: -460, y: -322, width: 1560, height: 802), scale: 2))
        #expect(export.region == CGRect(x: -500, y: -362, width: 1640, height: 882))
        #expect(export.pixelsPerUnit == 2)
        #expect(export.pixelSize == CGSize(width: 3280, height: 1764))
        #expect(!export.isReduced)
    }

    @Test func hasNothingToExportOnAnEmptyCanvas() {
        #expect(CanvasImageExport.wholeCanvas(drawn: nil, scale: 1) == nil)
    }

    @Test func exportsTheVisibleAreaAsTheScreenShowsIt() {
        let viewport = CanvasViewport(center: CGPoint(x: 100, y: 50), zoom: 0.5)
        let export = CanvasImageExport.visibleArea(of: viewport, in: CGSize(width: 800, height: 600), scale: 2)
        #expect(export.region == CGRect(x: -700, y: -550, width: 1600, height: 1200))
        // A unit takes half a point on screen, and each point takes two pixels: the picture is the view at 2×.
        #expect(export.pixelsPerUnit == 1)
        #expect(export.pixelSize == CGSize(width: 1600, height: 1200))
    }

    @Test func reducesAPictureLongerThanTheLimit() {
        let export = CanvasImageExport(region: CGRect(x: 0, y: 0, width: 10_000, height: 1_000), pixelsPerUnit: 3)
        #expect(export.isReduced)
        #expect(export.pixelsPerUnit == 1.6384)
        #expect(export.pixelSize == CGSize(width: 16_384, height: 1_638))
    }

    @Test func reducesAPictureWithTooManyPixels() {
        let export = CanvasImageExport(region: CGRect(x: 0, y: 0, width: 8_000, height: 8_000), pixelsPerUnit: 2)
        #expect(export.isReduced)
        #expect(export.pixelSize == CGSize(width: 8_192, height: 8_192))
        #expect(export.pixelSize.width * export.pixelSize.height <= CanvasImageExport.maximumPixelCount)
    }

    @Test func offersOnlyTheScalesThatFit() {
        let region = CGRect(x: 0, y: 0, width: 6_000, height: 2_000)
        #expect(CanvasImageExport.scales.filter { CanvasImageExport.fits(region, pixelsPerUnit: $0) } == [1, 2])
        #expect(CanvasImageExport.fits(CGRect(x: 0, y: 0, width: 500, height: 400), pixelsPerUnit: 3))
    }
}
