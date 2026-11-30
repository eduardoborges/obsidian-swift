import CoreGraphics
import Foundation

/// Where a card goes while it's dragged or resized: onto the grid, or in line with the cards around it.
///
/// A card lines up with another when one of its sides or its middle comes within `tolerance` of one of the
/// other card's, on each axis apart. Lining up with a card wins over the grid, which takes the card's top-left
/// corner, or the side being resized, to the nearest grid line.
public struct CanvasSnapping: Equatable, Sendable {
    /// The grid's spacing, the same as the dots the board draws.
    public static let gridSize: CGFloat = 20

    public var toGrid: Bool
    public var toObjects: Bool
    /// How close, in canvas units, a side has to come to another card's to snap to it.
    public var tolerance: CGFloat

    public init(toGrid: Bool, toObjects: Bool, tolerance: CGFloat) {
        self.toGrid = toGrid
        self.toObjects = toObjects
        self.tolerance = tolerance
    }

    /// A line the board draws where a card lines up with another.
    public struct Guide: Equatable, Sendable {
        public enum Axis: Sendable {
            /// A vertical line at `position` on the x axis.
            case vertical
            /// A horizontal line at `position` on the y axis.
            case horizontal
        }

        public let axis: Axis
        public let position: CGFloat
        /// Where the line starts and ends along its own direction, around both cards.
        public let start: CGFloat
        public let end: CGFloat
    }

    public struct Move: Equatable, Sendable {
        public var translation: CGSize
        public var guides: [Guide]
    }

    /// Snaps a move of `frame`, the rectangle around what's being dragged, by `translation`. `others` are the
    /// frames of the cards that stay where they are.
    public func move(_ frame: CGRect, by translation: CGSize, among others: [CGRect]) -> Move {
        let moved = frame.offsetBy(dx: translation.width, dy: translation.height)
        let dx = correction(along: .vertical, for: [moved.minX, moved.midX, moved.maxX], gridValue: moved.minX, among: others)
        let dy = correction(along: .horizontal, for: [moved.minY, moved.midY, moved.maxY], gridValue: moved.minY, among: others)
        let snapped = moved.offsetBy(dx: dx, dy: dy)
        return Move(
            translation: CGSize(width: translation.width + dx, height: translation.height + dy),
            guides: guides(for: snapped, among: others)
        )
    }

    /// Snaps the sides a resize moves. `frame` is the card's frame with the resize applied, and `handle` says
    /// which sides moved.
    public func resize(_ frame: CGRect, by handle: CanvasHandle, among others: [CGRect], minimum: CGSize) -> (frame: CGRect, guides: [Guide]) {
        var minX = frame.minX, maxX = frame.maxX, minY = frame.minY, maxY = frame.maxY
        if handle.movesMinX { minX += correction(along: .vertical, for: [minX], gridValue: minX, among: others) }
        if handle.movesMaxX { maxX += correction(along: .vertical, for: [maxX], gridValue: maxX, among: others) }
        if handle.movesMinY { minY += correction(along: .horizontal, for: [minY], gridValue: minY, among: others) }
        if handle.movesMaxY { maxY += correction(along: .horizontal, for: [maxY], gridValue: maxY, among: others) }
        // Snapping never makes the card smaller than it may be.
        if maxX - minX < minimum.width {
            if handle.movesMinX { minX = maxX - minimum.width } else { maxX = minX + minimum.width }
        }
        if maxY - minY < minimum.height {
            if handle.movesMinY { minY = maxY - minimum.height } else { maxY = minY + minimum.height }
        }
        let snapped = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
        return (snapped, guides(for: snapped, among: others))
    }

    /// How far to move along one axis so the closest of `values` meets another card's side or middle, or
    /// `gridValue` meets the grid.
    private func correction(along axis: Guide.Axis, for values: [CGFloat], gridValue: CGFloat, among others: [CGRect]) -> CGFloat {
        if toObjects {
            var best: CGFloat?
            for other in others {
                for target in Self.lines(of: other, axis) {
                    for value in values where abs(target - value) <= tolerance {
                        if abs(target - value) < abs(best ?? .infinity) {
                            best = target - value
                        }
                    }
                }
            }
            if let best { return best }
        }
        if toGrid {
            return (gridValue / Self.gridSize).rounded() * Self.gridSize - gridValue
        }
        return 0
    }

    /// The lines where `frame` meets another card's side or middle, each long enough to cover both cards.
    private func guides(for frame: CGRect, among others: [CGRect]) -> [Guide] {
        guard toObjects else { return [] }
        var guides: [Guide] = []
        for axis in [Guide.Axis.vertical, .horizontal] {
            for position in Self.lines(of: frame, axis) {
                let matching = others.filter { other in Self.lines(of: other, axis).contains { abs($0 - position) < 0.5 } }
                guard !matching.isEmpty else { continue }
                let span = matching.reduce(frame) { $0.union($1) }
                guides.append(axis == .vertical
                    ? Guide(axis: axis, position: position, start: span.minY, end: span.maxY)
                    : Guide(axis: axis, position: position, start: span.minX, end: span.maxX))
            }
        }
        return guides
    }

    private static func lines(of frame: CGRect, _ axis: Guide.Axis) -> [CGFloat] {
        axis == .vertical ? [frame.minX, frame.midX, frame.maxX] : [frame.minY, frame.midY, frame.maxY]
    }
}
