import CoreGraphics
import Foundation

/// A whole canvas drawn small, as a note shows an embedded canvas: everything in it, scaled down to fit a box and
/// centered there, with room around it. Points in the box count from its top-left corner, `y` growing downward.
public struct CanvasThumbnail: Equatable, Sendable {
    /// Room around the drawing, in points.
    public static let padding: CGFloat = 16
    /// An embed of a tall canvas shrinks to this height rather than taking over the note.
    public static let maximumHeight: CGFloat = 400
    /// An embed of a wide, flat canvas still gets this much height.
    public static let minimumHeight: CGFloat = 120
    /// A small canvas isn't drawn larger than it shows at 100%, as Zoom to Fit doesn't zoom past it.
    public static let maximumScale: CGFloat = 1

    /// The part of the canvas drawn, in canvas units.
    public let content: CGRect
    /// The box, in points.
    public let size: CGSize
    /// Points per canvas unit.
    public let scale: CGFloat
    /// Where the content's top-left corner lands in the box.
    public let origin: CGPoint

    /// Fits `content` in a box of `size` points, centered, with `padding` points on every side.
    public init(content: CGRect, size: CGSize, padding: CGFloat = Self.padding) {
        self.content = content
        self.size = size
        scale = Self.scale(fitting: content.size, in: CGSize(width: size.width - 2 * padding, height: size.height - 2 * padding))
        origin = CGPoint(
            x: (size.width - content.width * scale) / 2,
            y: (size.height - content.height * scale) / 2
        )
    }

    /// How tall a box `width` points wide is for `content`: the content's height at the scale that fits its width,
    /// kept between `minimumHeight` and `maximumHeight`.
    public static func height(
        for content: CGRect,
        width: CGFloat,
        padding: CGFloat = Self.padding,
        minimumHeight: CGFloat = Self.minimumHeight,
        maximumHeight: CGFloat = Self.maximumHeight
    ) -> CGFloat {
        let scale = scale(fitting: content.size, in: CGSize(width: width - 2 * padding, height: .infinity))
        let natural = (content.height * scale + 2 * padding).rounded(.up)
        return min(max(natural, minimumHeight), max(maximumHeight, minimumHeight))
    }

    public func point(_ canvasPoint: CGPoint) -> CGPoint {
        CGPoint(x: origin.x + (canvasPoint.x - content.minX) * scale, y: origin.y + (canvasPoint.y - content.minY) * scale)
    }

    public func rect(_ canvasRect: CGRect) -> CGRect {
        CGRect(origin: point(canvasRect.origin), size: CGSize(width: canvasRect.width * scale, height: canvasRect.height * scale))
    }

    /// Maps canvas units to points in the box, for drawing the canvas in its own units.
    public var transform: CGAffineTransform {
        CGAffineTransform(translationX: origin.x, y: origin.y)
            .scaledBy(x: scale, y: scale)
            .translatedBy(x: -content.minX, y: -content.minY)
    }

    /// The largest scale up to `maximumScale` that fits `content` in `room`. A side of zero length fits at any
    /// scale, and a box with no room left draws nothing.
    private static func scale(fitting content: CGSize, in room: CGSize) -> CGFloat {
        let fits = min(
            content.width > 0 ? room.width / content.width : .infinity,
            content.height > 0 ? room.height / content.height : .infinity
        )
        return max(min(fits, maximumScale), 0)
    }
}

extension CanvasScene {
    /// The rectangle around everything drawn: every node, and every edge with its arrowheads. `nil` for a
    /// canvas without nodes.
    public var bounds: CGRect? {
        let frames = nodes.map(\.frame) + edges.map(\.bounds)
        return frames.dropFirst().reduce(frames.first) { $0?.union($1) }
    }
}
