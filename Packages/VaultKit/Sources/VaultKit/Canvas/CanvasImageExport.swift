import CoreGraphics
import Foundation

/// What Export as Image draws, and the size of the picture: a rectangle of the canvas and how many pixels each
/// canvas unit takes. The whole canvas exports at 1, 2 or 3 pixels per unit, and the visible area at the
/// view's zoom times that, so it looks as it does on screen.
public struct CanvasImageExport: Equatable, Sendable {
    public enum Area: String, CaseIterable, Sendable {
        case wholeCanvas
        case visibleArea
    }

    /// The scales the export offers, in pixels per point.
    public static let scales: [CGFloat] = [1, 2, 3]
    /// The longest side a picture gets, the limit most image editors and browsers take.
    public static let maximumPixelSide: CGFloat = 16_384
    /// At most 64 megapixels, which take 256 MB to draw before they're compressed.
    public static let maximumPixelCount: CGFloat = 8_192 * 8_192
    /// Room around the whole canvas, in canvas units.
    public static let margin: CGFloat = 40

    /// The rectangle of the canvas in the picture, in canvas units.
    public let region: CGRect
    /// Pixels per canvas unit, after any reduction to the size limits.
    public let pixelsPerUnit: CGFloat
    /// The picture's size in pixels.
    public let pixelSize: CGSize
    /// Whether the scale asked for made a picture past the size limits, so it's drawn at the largest that fits.
    public let isReduced: Bool

    /// The picture of `region` at `pixelsPerUnit`, or at the largest scale under the size limits.
    public init(region: CGRect, pixelsPerUnit requested: CGFloat) {
        self.region = region
        let largest = Self.largestPixelsPerUnit(for: region.size)
        pixelsPerUnit = min(requested, largest)
        isReduced = requested > largest
        pixelSize = CGSize(
            width: max((region.width * pixelsPerUnit).rounded(), 1),
            height: max((region.height * pixelsPerUnit).rounded(), 1)
        )
    }

    /// Everything in the canvas, with `margin` around it. `drawn` is the rectangle around what the board draws,
    /// labels above cards and groups included. `nil` for an empty canvas, which Obsidian doesn't export either.
    public static func wholeCanvas(drawn: CGRect?, scale: CGFloat) -> CanvasImageExport? {
        guard let drawn, !drawn.isNull else { return nil }
        return CanvasImageExport(region: drawn.insetBy(dx: -margin, dy: -margin), pixelsPerUnit: scale)
    }

    /// What the view of `size` points shows at `viewport`, at `scale` pixels per point.
    public static func visibleArea(of viewport: CanvasViewport, in size: CGSize, scale: CGFloat) -> CanvasImageExport {
        CanvasImageExport(region: viewport.visibleRect(in: size), pixelsPerUnit: viewport.zoom * scale)
    }

    /// The most pixels per canvas unit a rectangle of `size` can take under both limits.
    public static func largestPixelsPerUnit(for size: CGSize) -> CGFloat {
        guard size.width > 0, size.height > 0 else { return .infinity }
        return min(
            maximumPixelSide / max(size.width, size.height),
            (maximumPixelCount / (size.width * size.height)).squareRoot()
        )
    }

    /// Whether `scale` makes a picture of this area within the limits. The export offers only those, and its
    /// smallest scale, which it reduces when even that is too big.
    public static func fits(_ region: CGRect, pixelsPerUnit: CGFloat) -> Bool {
        pixelsPerUnit <= largestPixelsPerUnit(for: region.size)
    }
}
