import CoreGraphics
import Foundation

/// Align, from the canvas's selection menu: lines the cards up on one side or along their middles.
public enum CanvasAlignment: CaseIterable, Sendable {
    case left, center, right, top, middle, bottom
}

/// Arrange, from the canvas's selection menu.
public enum CanvasArrangement: CaseIterable, Sendable {
    /// Left to right, tops lined up.
    case row
    /// Top to bottom, left sides lined up.
    case column
    /// Rows about as many as the columns, in reading order.
    case grid
}

public enum CanvasAxis: Sendable {
    case horizontal, vertical
}

/// Where a card's frame can be dragged to resize it: a side or a corner.
public enum CanvasHandle: CaseIterable, Sendable {
    case top, right, bottom, left, topLeft, topRight, bottomLeft, bottomRight

    var movesMinX: Bool { [.left, .topLeft, .bottomLeft].contains(self) }
    var movesMaxX: Bool { [.right, .topRight, .bottomRight].contains(self) }
    var movesMinY: Bool { [.top, .topLeft, .topRight].contains(self) }
    var movesMaxY: Bool { [.bottom, .bottomLeft, .bottomRight].contains(self) }

    public var isCorner: Bool {
        (movesMinX || movesMaxX) && (movesMinY || movesMaxY)
    }

    /// How far from a card's border, in canvas units, a press resizes it or grabs a connection handle: `points`
    /// on screen at `zoom`, but no more than a sixth of the card's shorter side. Zoomed far out, a fixed number
    /// of points would cover the whole card, and a press anywhere on it would resize it instead of moving it.
    public static func reach(_ points: CGFloat, zoom: CGFloat, in frame: CGRect) -> CGFloat {
        min(points / zoom, min(frame.width, frame.height) / 6)
    }

    /// The handle under the point: within `tolerance` of the frame's border, inside or out. Corners take a
    /// square `tolerance` and a bit along each side, so they're easy to grab.
    public static func at(_ point: CGPoint, of frame: CGRect, tolerance: CGFloat) -> CanvasHandle? {
        guard frame.insetBy(dx: -tolerance, dy: -tolerance).contains(point) else { return nil }
        let corner = tolerance * 2
        let nearLeft = point.x < frame.minX + tolerance
        let nearRight = point.x > frame.maxX - tolerance
        let nearTop = point.y < frame.minY + tolerance
        let nearBottom = point.y > frame.maxY - tolerance
        let inLeftCorner = point.x < frame.minX + corner
        let inRightCorner = point.x > frame.maxX - corner
        let inTopCorner = point.y < frame.minY + corner
        let inBottomCorner = point.y > frame.maxY - corner
        switch true {
        case (nearTop && inLeftCorner) || (nearLeft && inTopCorner): return .topLeft
        case (nearTop && inRightCorner) || (nearRight && inTopCorner): return .topRight
        case (nearBottom && inLeftCorner) || (nearLeft && inBottomCorner): return .bottomLeft
        case (nearBottom && inRightCorner) || (nearRight && inBottomCorner): return .bottomRight
        case nearTop: return .top
        case nearBottom: return .bottom
        case nearLeft: return .left
        case nearRight: return .right
        default: return nil
        }
    }

    /// The frame after dragging this handle by `translation`, no smaller than `minimum`. With `keepingRatio`
    /// the frame keeps its proportions: a corner follows whichever way the pointer moved further, and a side
    /// carries the other dimension along. The opposite side or corner stays put.
    public func resizing(_ frame: CGRect, by translation: CGSize, keepingRatio: Bool, minimum: CGSize) -> CGRect {
        var minX = frame.minX, maxX = frame.maxX, minY = frame.minY, maxY = frame.maxY
        if movesMinX { minX = min(minX + translation.width, maxX - minimum.width) }
        if movesMaxX { maxX = max(maxX + translation.width, minX + minimum.width) }
        if movesMinY { minY = min(minY + translation.height, maxY - minimum.height) }
        if movesMaxY { maxY = max(maxY + translation.height, minY + minimum.height) }
        var width = maxX - minX, height = maxY - minY

        if keepingRatio, frame.width > 0, frame.height > 0 {
            let ratio = frame.width / frame.height
            let followsWidth: Bool = switch self {
            case .left, .right: true
            case .top, .bottom: false
            default: abs(width / frame.width - 1) >= abs(height / frame.height - 1)
            }
            if followsWidth {
                height = width / ratio
            } else {
                width = height * ratio
            }
            if height < minimum.height { (height, width) = (minimum.height, minimum.height * ratio) }
            if width < minimum.width { (width, height) = (minimum.width, minimum.width / ratio) }
        }

        // The side that doesn't move stays where it was. A side handle grows the other dimension from its middle.
        let x = movesMinX ? frame.maxX - width : (movesMaxX ? frame.minX : frame.midX - width / 2)
        let y = movesMinY ? frame.maxY - height : (movesMaxY ? frame.minY : frame.midY - height / 2)
        return CGRect(x: x, y: y, width: width, height: height)
    }
}

extension CanvasFile {
    /// The nodes a selection box takes: cards it touches, and groups it holds whole, so a box drawn inside a
    /// group picks cards rather than the group around them.
    public func nodes(selectedBy rect: CGRect) -> [CanvasNode] {
        nodes.filter { node in
            node.isGroup ? rect.contains(node.frame) : rect.intersects(node.frame)
        }
    }

    // MARK: Align, distribute and arrange

    /// Lines the nodes up with the edge or middle of the rectangle around them. A group brings what's inside it.
    public mutating func align(_ ids: Set<String>, _ alignment: CanvasAlignment) {
        let movers = topLevelNodes(in: ids)
        guard movers.count > 1, let bounds = frame(of: Set(movers.map(\.node.id))) else { return }
        for (node, moving) in movers {
            let frame = node.frame
            let (dx, dy): (CGFloat, CGFloat) = switch alignment {
            case .left: (bounds.minX - frame.minX, 0)
            case .center: (bounds.midX - frame.midX, 0)
            case .right: (bounds.maxX - frame.maxX, 0)
            case .top: (0, bounds.minY - frame.minY)
            case .middle: (0, bounds.midY - frame.midY)
            case .bottom: (0, bounds.maxY - frame.maxY)
            }
            moveNodes(moving, x: dx, y: dy)
        }
    }

    /// Spaces the nodes evenly between the first and the last along the axis, which stay where they are.
    public mutating func distribute(_ ids: Set<String>, along axis: CanvasAxis) {
        let movers = topLevelNodes(in: ids).sorted { a, b in
            axis == .horizontal ? (a.node.frame.minX, a.node.frame.minY) < (b.node.frame.minX, b.node.frame.minY)
                : (a.node.frame.minY, a.node.frame.minX) < (b.node.frame.minY, b.node.frame.minX)
        }
        guard movers.count > 2, let first = movers.first?.node, let last = movers.last?.node else { return }
        let length = { (node: CanvasNode) in axis == .horizontal ? node.frame.width : node.frame.height }
        let span = axis == .horizontal ? last.frame.maxX - first.frame.minX : last.frame.maxY - first.frame.minY
        let gap = (span - movers.map { length($0.node) }.reduce(0, +)) / CGFloat(movers.count - 1)
        var position = axis == .horizontal ? first.frame.maxX + gap : first.frame.maxY + gap
        for (node, moving) in movers.dropFirst().dropLast() {
            let start = axis == .horizontal ? node.frame.minX : node.frame.minY
            moveNodes(moving, x: axis == .horizontal ? position - start : 0, y: axis == .vertical ? position - start : 0)
            position += length(node) + gap
        }
    }

    /// Lays the nodes out from the top-left corner of the rectangle around them, `spacing` units apart, in the
    /// order they read: top to bottom, then left to right.
    public mutating func arrange(_ ids: Set<String>, _ arrangement: CanvasArrangement, spacing: CGFloat = 20) {
        let movers = topLevelNodes(in: ids)
        guard movers.count > 1, let bounds = frame(of: Set(movers.map(\.node.id))) else { return }
        let ordered = movers.sorted { a, b in
            switch arrangement {
            case .row: (a.node.frame.minX, a.node.frame.minY) < (b.node.frame.minX, b.node.frame.minY)
            case .column, .grid: (a.node.frame.minY, a.node.frame.minX) < (b.node.frame.minY, b.node.frame.minX)
            }
        }
        let columns = switch arrangement {
        case .row: ordered.count
        case .column: 1
        case .grid: Int(Double(ordered.count).squareRoot().rounded(.up))
        }
        // Each column is as wide as its widest node and each row as tall as its tallest.
        let cells = ordered.indices.map { $0.quotientAndRemainder(dividingBy: columns) }
        var widths = [CGFloat](repeating: 0, count: columns)
        var heights = [CGFloat](repeating: 0, count: (ordered.count + columns - 1) / columns)
        for ((node, _), cell) in zip(ordered, cells) {
            widths[cell.remainder] = max(widths[cell.remainder], node.frame.width)
            heights[cell.quotient] = max(heights[cell.quotient], node.frame.height)
        }
        for ((node, moving), cell) in zip(ordered, cells) {
            let x = bounds.minX + widths.prefix(cell.remainder).reduce(0, +) + spacing * CGFloat(cell.remainder)
            let y = bounds.minY + heights.prefix(cell.quotient).reduce(0, +) + spacing * CGFloat(cell.quotient)
            moveNodes(moving, x: x - node.frame.minX, y: y - node.frame.minY)
        }
    }

    /// The nodes with these ids that aren't inside a group among them, since those move with their group, each
    /// with what moves along: itself, and what's inside it when it's a group. Worked out before anything moves.
    private func topLevelNodes(in ids: Set<String>) -> [(node: CanvasNode, moving: Set<String>)] {
        let selected = nodes.filter { ids.contains($0.id) }
        let groups = selected.filter(\.isGroup)
        return selected
            .filter { node in !groups.contains { $0.id != node.id && $0.frame.contains(node.frame) } }
            .map { ($0, nodesMoving(with: [$0.id])) }
    }

    /// Moves the nodes by whole units.
    private mutating func moveNodes(_ ids: Set<String>, x dx: CGFloat, y dy: CGFloat) {
        moveNodes(ids, x: Int(dx.rounded()), y: Int(dy.rounded()))
    }
}
