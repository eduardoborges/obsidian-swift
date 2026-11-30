import CoreGraphics
import Foundation

/// The part of a canvas a view shows: the canvas point in the middle of the view, and the zoom.
///
/// View coordinates start at the view's top-left corner, in points, with `y` growing downward as it does on
/// the canvas. A zoom of 1 draws one canvas unit as one point.
public struct CanvasViewport: Equatable, Sendable {
    /// Obsidian's limit, which fits a board about 14 times wider than the view.
    public static let minimumZoom: CGFloat = 0.0625
    public static let maximumZoom: CGFloat = 4
    /// The levels that Zoom In and Zoom Out step through.
    public static let zoomLevels: [CGFloat] = [0.0625, 0.1, 0.15, 0.25, 0.33, 0.5, 0.67, 0.8, 1, 1.25, 1.5, 2, 3, 4]
    /// Below this zoom a card's text is too small to read, so cards draw as plain shapes.
    public static let contentZoomThreshold: CGFloat = 0.3
    /// With more cards than this on screen, cards draw as plain shapes too, so a large board stays fast. Laying
    /// out a card's content takes about a millisecond, which this many cards turn into a short pause.
    public static let maximumCardsWithContent = 100

    public var center: CGPoint
    public private(set) var zoom: CGFloat

    public init(center: CGPoint = .zero, zoom: CGFloat = 1) {
        self.center = center
        self.zoom = Self.clamped(zoom)
    }

    public static func clamped(_ zoom: CGFloat) -> CGFloat {
        guard zoom.isFinite else { return 1 }
        return min(max(zoom, minimumZoom), maximumZoom)
    }

    // MARK: Converting between the canvas and the view

    public func viewPoint(_ canvasPoint: CGPoint, in size: CGSize) -> CGPoint {
        CGPoint(
            x: (canvasPoint.x - center.x) * zoom + size.width / 2,
            y: (canvasPoint.y - center.y) * zoom + size.height / 2
        )
    }

    public func canvasPoint(_ viewPoint: CGPoint, in size: CGSize) -> CGPoint {
        CGPoint(
            x: (viewPoint.x - size.width / 2) / zoom + center.x,
            y: (viewPoint.y - size.height / 2) / zoom + center.y
        )
    }

    public func viewRect(_ canvasRect: CGRect, in size: CGSize) -> CGRect {
        let origin = viewPoint(canvasRect.origin, in: size)
        return CGRect(x: origin.x, y: origin.y, width: canvasRect.width * zoom, height: canvasRect.height * zoom)
    }

    /// The canvas rectangle the view shows, grown by `margin` points on each side, so a view can lay out
    /// cards just before they scroll in.
    public func visibleRect(in size: CGSize, margin: CGFloat = 0) -> CGRect {
        let origin = canvasPoint(CGPoint(x: -margin, y: -margin), in: size)
        return CGRect(
            x: origin.x,
            y: origin.y,
            width: (size.width + 2 * margin) / zoom,
            height: (size.height + 2 * margin) / zoom
        )
    }

    // MARK: Moving

    /// Moves the canvas with the pointer: `translation` points right and down move what's under the pointer
    /// the same way.
    public mutating func pan(by translation: CGSize) {
        center.x -= translation.width / zoom
        center.y -= translation.height / zoom
    }

    /// Zooms while the canvas point under `viewPoint` stays where it is, as a pinch or ⌘-scroll does.
    public mutating func zoom(to newZoom: CGFloat, keeping viewPoint: CGPoint, in size: CGSize) {
        let anchor = canvasPoint(viewPoint, in: size)
        zoom = Self.clamped(newZoom)
        center = CGPoint(
            x: anchor.x - (viewPoint.x - size.width / 2) / zoom,
            y: anchor.y - (viewPoint.y - size.height / 2) / zoom
        )
    }

    public mutating func zoom(by factor: CGFloat, keeping viewPoint: CGPoint, in size: CGSize) {
        zoom(to: zoom * factor, keeping: viewPoint, in: size)
    }

    /// The next level in `zoomLevels` above the current zoom, for Zoom In.
    public var zoomLevelAbove: CGFloat {
        Self.zoomLevels.first { $0 > zoom * 1.001 } ?? Self.maximumZoom
    }

    /// The next level in `zoomLevels` below the current zoom, for Zoom Out.
    public var zoomLevelBelow: CGFloat {
        Self.zoomLevels.last { $0 < zoom / 1.001 } ?? Self.minimumZoom
    }

    /// The viewport that shows all of `rect`, centered, with `padding` points around it. It never zooms past
    /// `maximumZoom`, so a small card isn't blown up past the size its text was laid out at.
    public static func fitting(_ rect: CGRect, in size: CGSize, padding: CGFloat, maximumZoom: CGFloat = 1) -> CanvasViewport {
        let available = CGSize(width: max(size.width - 2 * padding, 1), height: max(size.height - 2 * padding, 1))
        let fits = min(
            rect.width > 0 ? available.width / rect.width : .infinity,
            rect.height > 0 ? available.height / rect.height : .infinity
        )
        return CanvasViewport(center: CGPoint(x: rect.midX, y: rect.midY), zoom: min(fits, maximumZoom))
    }

    /// The viewport that keeps this zoom and moves just far enough to show all of `rect`, with `padding`
    /// points around it. A rectangle too big for the view is centered on that axis.
    public func revealing(_ rect: CGRect, in size: CGSize, padding: CGFloat) -> CanvasViewport {
        let visible = visibleRect(in: size, margin: -padding)
        var moved = self
        func shift(_ low: CGFloat, _ high: CGFloat, _ visibleLow: CGFloat, _ visibleHigh: CGFloat) -> CGFloat {
            if high - low > visibleHigh - visibleLow { return (low + high) / 2 - (visibleLow + visibleHigh) / 2 }
            if low < visibleLow { return low - visibleLow }
            if high > visibleHigh { return high - visibleHigh }
            return 0
        }
        moved.center.x += shift(rect.minX, rect.maxX, visible.minX, visible.maxX)
        moved.center.y += shift(rect.minY, rect.maxY, visible.minY, visible.maxY)
        return moved
    }

    /// The viewport a fraction `progress` of the way from this one to `target`, for animating between them.
    /// The zoom changes geometrically, so zooming in and out take the same time.
    public func interpolated(to target: CanvasViewport, progress: CGFloat) -> CanvasViewport {
        let t = min(max(progress, 0), 1)
        return CanvasViewport(
            center: CGPoint(x: center.x + (target.center.x - center.x) * t, y: center.y + (target.center.y - center.y) * t),
            zoom: zoom * pow(target.zoom / zoom, t)
        )
    }

    // MARK: Detail

    /// Whether cards show what they hold, or plain shapes in their colors that cost almost nothing to draw.
    public func showsCardContent(visibleCards: Int) -> Bool {
        zoom >= Self.contentZoomThreshold && visibleCards <= Self.maximumCardsWithContent
    }
}
