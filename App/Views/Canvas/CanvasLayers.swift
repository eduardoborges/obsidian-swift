import AppKit
import SwiftUI
import VaultKit

/// Obsidian's dot grid, which shows the board moving when no card is in sight. Dots that would crowd closer
/// than 16 points thin out to every second one, then every fourth.
struct CanvasGrid: View {
    let viewport: CanvasViewport

    private static let spacing: CGFloat = 20
    private static let minimumGap: CGFloat = 16

    var body: some View {
        Canvas { context, size in
            var spacing = Self.spacing
            while spacing * viewport.zoom < Self.minimumGap {
                spacing *= 2
            }
            let step = spacing * viewport.zoom
            let origin = viewport.viewPoint(.zero, in: size)
            let firstX = origin.x - (origin.x / step).rounded(.down) * step
            let firstY = origin.y - (origin.y / step).rounded(.down) * step
            let dot: CGFloat = 1.5
            var dots = Path()
            for x in stride(from: firstX, through: size.width, by: step) {
                for y in stride(from: firstY, through: size.height, by: step) {
                    dots.addRect(CGRect(x: x - dot / 2, y: y - dot / 2, width: dot, height: dot))
                }
            }
            context.fill(dots, with: .color(.secondary.opacity(0.35)))
        }
        .accessibilityHidden(true)
    }
}

/// The edges, drawn in one pass at screen resolution, so lines stay sharp at any zoom. When the cards are too
/// small to show their content, they're drawn here too, as shapes in their colors.
struct CanvasEdgeLayer: View {
    let edges: [CanvasScene.Edge]
    let outlines: [CanvasNode]
    /// The selected cards among `outlines`, which get the same ring a card with content does.
    let selection: Set<String>
    /// The selected connections, drawn with a ring of the accent color around their line.
    var selectedEdges: Set<String> = []
    let viewport: CanvasViewport

    private static let labelSize: CGFloat = 14
    /// The most room a label's text takes before it wraps or is cut.
    private static let labelLimit = CGSize(width: 320, height: 200)

    var body: some View {
        Canvas { context, size in
            let origin = viewport.viewPoint(.zero, in: size)
            let zoom = viewport.zoom
            context.translateBy(x: origin.x, y: origin.y)
            context.scaleBy(x: zoom, y: zoom)
            // At least a point wide on screen, so edges stay visible when zoomed far out.
            let lineWidth = max(CanvasShapes.edgeWidth, 1 / zoom)

            drawEdges(in: &context, lineWidth: lineWidth)
            drawOutlines(in: &context, lineWidth: lineWidth)

            // Labels go last, over the lines and the shapes. Text under about 5 points can't be read.
            guard Self.labelSize * zoom >= 5 else { return }
            for edge in edges {
                guard let label = Self.label(of: edge) else { continue }
                let text = context.resolve(Text(label).font(.system(size: Self.labelSize)).foregroundStyle(.secondary))
                let pill = Self.pill(around: text.measure(in: Self.labelLimit), at: edge.curve.midpoint)
                context.fill(Path(roundedRect: pill, cornerRadius: 6), with: .color(CanvasMetrics.background))
                context.draw(text, in: pill.insetBy(dx: 6, dy: 3))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Where `edge`'s label goes, in canvas units, with its text measured by AppKit. Export as Image keeps it
    /// inside the picture.
    static func labelFrame(of edge: CanvasScene.Edge) -> CGRect? {
        guard let label = label(of: edge) else { return nil }
        let text = NSAttributedString(string: label, attributes: [.font: NSFont.systemFont(ofSize: labelSize)])
        let bounds = text.boundingRect(with: labelLimit, options: [.usesLineFragmentOrigin, .usesFontLeading])
        let size = CGSize(width: ceil(bounds.width), height: ceil(min(bounds.height, labelLimit.height)))
        return pill(around: size, at: edge.curve.midpoint)
    }

    private static func label(of edge: CanvasScene.Edge) -> String? {
        guard let label = edge.edge.label?.trimmingCharacters(in: .whitespacesAndNewlines), !label.isEmpty else { return nil }
        return label
    }

    /// The rounded box behind a label's text, centered on the connection's midpoint.
    private static func pill(around textSize: CGSize, at center: CGPoint) -> CGRect {
        CGRect(
            x: center.x - textSize.width / 2 - 6,
            y: center.y - textSize.height / 2 - 3,
            width: textSize.width + 12,
            height: textSize.height + 6
        )
    }

    private func drawEdges(in context: inout GraphicsContext, lineWidth: CGFloat) {
        if !selectedEdges.isEmpty {
            var selected = Path()
            for edge in edges where selectedEdges.contains(edge.id) {
                let curve = edge.curve
                selected.move(to: curve.fromAnchor)
                selected.addLine(to: curve.start)
                selected.addCurve(to: curve.end, control1: curve.control1, control2: curve.control2)
                selected.addLine(to: curve.toAnchor)
            }
            context.stroke(selected, with: .color(.accentColor.opacity(0.5)), style: StrokeStyle(lineWidth: lineWidth + 6 / viewport.zoom, lineCap: .round, lineJoin: .round))
        }
        CanvasShapes.drawEdges(edges, in: &context, lineWidth: lineWidth)
    }

    private func drawOutlines(in context: inout GraphicsContext, lineWidth: CGFloat) {
        guard !outlines.isEmpty else { return }
        CanvasShapes.drawCards(outlines, in: &context, lineWidth: lineWidth)

        let width = CanvasMetrics.selectionWidth(zoom: viewport.zoom)
        for node in outlines where selection.contains(node.id) {
            let ring = Path(
                roundedRect: node.frame.insetBy(dx: -width * 1.5, dy: -width * 1.5),
                cornerRadius: CanvasMetrics.cornerRadius + width * 1.5
            )
            context.stroke(ring, with: .color(.accentColor), lineWidth: width)
        }
    }
}

/// A canvas's shapes drawn in canvas units: edges, and cards and groups without what they hold. The board draws
/// its edges this way, and its cards too when they're too small to read, and so does a canvas embedded in a note.
///
/// Lines and shapes of one color go into one path each, so a board of thousands of cards takes a handful of
/// draw calls instead of one per card.
enum CanvasShapes {
    static let edgeWidth: CGFloat = 3

    /// Each edge's line and the arrowheads its ends ask for, in the edge's color.
    static func drawEdges(_ edges: [CanvasScene.Edge], in context: inout GraphicsContext, lineWidth: CGFloat) {
        var lines: [CanvasColor?: Path] = [:]
        var arrows: [CanvasColor?: Path] = [:]
        for edge in edges {
            let curve = edge.curve
            let color = edge.edge.color
            lines[color, default: Path()].move(to: curve.fromAnchor)
            lines[color, default: Path()].addLine(to: curve.start)
            lines[color, default: Path()].addCurve(to: curve.end, control1: curve.control1, control2: curve.control2)
            lines[color, default: Path()].addLine(to: curve.toAnchor)
            if edge.edge.from.shape == .arrow {
                arrows[color, default: Path()].addLines(curve.fromArrowhead)
                arrows[color, default: Path()].closeSubpath()
            }
            if edge.edge.to.shape == .arrow {
                arrows[color, default: Path()].addLines(curve.toArrowhead)
                arrows[color, default: Path()].closeSubpath()
            }
        }
        let style = StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round)
        for (color, path) in lines {
            context.stroke(path, with: .color(color?.color ?? CanvasMetrics.defaultColor), style: style)
        }
        for (color, path) in arrows {
            context.fill(path, with: .color(color?.color ?? CanvasMetrics.defaultColor))
        }
    }

    /// Cards as rounded rectangles in their colors, which hide what's under them, with a dashed border for a
    /// node of a type the app doesn't know.
    static func drawCards(_ cards: [CanvasNode], in context: inout GraphicsContext, lineWidth: CGFloat) {
        var backgrounds = Path()
        var shapes: [CanvasColor?: Path] = [:]
        var unknown = Path()
        for node in cards {
            let shape = Path(roundedRect: node.frame, cornerRadius: CanvasMetrics.cornerRadius)
            backgrounds.addPath(shape)
            // A color the app can't read draws like no color at all.
            shapes[node.tint == nil ? nil : node.color, default: Path()].addPath(shape)
            if case .unknown = node.content {
                unknown.addPath(shape)
            }
        }
        context.fill(backgrounds, with: .color(CanvasMetrics.background))
        for (color, path) in shapes {
            let tint = color?.color ?? CanvasMetrics.defaultColor
            context.fill(path, with: .color(tint.opacity(color == nil ? 0.12 : 0.3)))
            context.stroke(path, with: .color(tint), lineWidth: lineWidth)
        }
        // The dashes go over the solid border, in the board's color.
        context.stroke(unknown, with: .color(CanvasMetrics.background), style: StrokeStyle(lineWidth: lineWidth, dash: [4 * lineWidth, 3 * lineWidth]))
    }

    /// Groups tinted as the board tints them, without their labels or background images. They don't hide what's
    /// under them, so a group inside another shows through it.
    static func drawGroups(_ groups: [CanvasNode], in context: inout GraphicsContext, lineWidth: CGFloat) {
        for group in groups {
            let shape = Path(roundedRect: group.frame, cornerRadius: CanvasMetrics.cornerRadius)
            let tint = group.tint ?? CanvasMetrics.defaultColor
            context.fill(shape, with: .color(tint.opacity(group.tint == nil ? 0.05 : 0.1)))
            context.stroke(shape, with: .color(tint.opacity(group.tint == nil ? 0.5 : 1)), lineWidth: lineWidth)
        }
    }
}

/// The connections on screen as elements VoiceOver can find and act on, one at the middle of each line. The edge
/// layer draws every line into one picture, which VoiceOver can't look into. Laid out in canvas units like the
/// cards, so a pan moves the layer rather than each element.
struct CanvasEdgeAccessibility: View {
    let viewer: CanvasViewer
    let edges: [CanvasScene.Edge]
    let viewport: CanvasViewport
    let size: CGSize

    private static let side: CGFloat = 24

    var body: some View {
        let origin = viewport.viewPoint(.zero, in: size)
        let isEditable = viewer.isEditable
        ZStack(alignment: .topLeading) {
            ForEach(edges) { edge in
                let middle = edge.curve.midpoint
                Color.clear
                    .frame(width: Self.side, height: Self.side)
                    .contentShape(.rect)
                    .offset(x: middle.x - Self.side / 2, y: middle.y - Self.side / 2)
                    .accessibilityElement()
                    .accessibilityLabel(viewer.accessibilityTitle(of: edge.edge))
                    .accessibilityAddTraits(viewer.selectedEdges.contains(edge.id) ? .isSelected : [])
                    .accessibilityActions {
                        Button("Select") { viewer.selectConnection(edge.id) }
                        Button("Follow Connection") { viewer.followConnection(edge.edge, near: edge.curve.fromAnchor) }
                        if isEditable {
                            Button("Edit Label") { viewer.beginEditing(.edgeLabel(edge.id)) }
                            Button("Remove") {
                                viewer.selectConnection(edge.id)
                                viewer.removeSelection()
                            }
                        }
                    }
            }
        }
        .frame(width: 0, height: 0, alignment: .topLeading)
        .scaleEffect(viewport.zoom, anchor: .topLeading)
        .offset(x: origin.x, y: origin.y)
        .allowsHitTesting(false)
    }
}

/// Puts nodes at their canvas positions, then scales and moves the whole layer to the viewport, so a pan
/// moves one layer instead of every card.
struct CanvasNodeLayer<Content: View>: View {
    let nodes: [CanvasNode]
    let viewport: CanvasViewport
    let size: CGSize
    @ViewBuilder let content: (CanvasNode) -> Content

    var body: some View {
        let origin = viewport.viewPoint(.zero, in: size)
        ZStack(alignment: .topLeading) {
            ForEach(nodes) { node in
                content(node)
                    .frame(width: CGFloat(node.width), height: CGFloat(node.height))
                    .offset(x: CGFloat(node.x), y: CGFloat(node.y))
            }
        }
        // Neither the offsets nor the scale change layout, so without this the layer would be as big as its
        // largest card in canvas units, and a big group would stretch the board and the window past the screen.
        .frame(width: 0, height: 0, alignment: .topLeading)
        .scaleEffect(viewport.zoom, anchor: .topLeading)
        .offset(x: origin.x, y: origin.y)
    }
}

/// A group: a tinted rounded rectangle with its label above and its background image.
struct CanvasGroupView: View, Equatable {
    let node: CanvasNode
    let label: String?
    let background: VaultItem?
    let backgroundStyle: CanvasBackgroundStyle
    let zoom: CGFloat
    let isSelected: Bool
    /// Goes up when a file in the vault changes, so an edited background loads again.
    let generation: Int
    /// The background, read ahead for a picture, which is drawn before the image could load.
    var preloadedImage: LoadedImage?
    @State private var image: LoadedImage?

    private struct Reload: Hashable {
        let url: URL?
        let generation: Int
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.node == rhs.node && lhs.label == rhs.label && lhs.background == rhs.background
            && lhs.backgroundStyle == rhs.backgroundStyle && lhs.zoom == rhs.zoom && lhs.isSelected == rhs.isSelected
            && lhs.generation == rhs.generation
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: CanvasMetrics.cornerRadius)
        let tint = node.tint ?? CanvasMetrics.defaultColor
        ZStack {
            if let image = image ?? preloadedImage {
                backgroundImage(image)
            }
            shape.fill(tint.opacity(node.tint == nil ? 0.05 : 0.1))
        }
        .frame(width: CGFloat(node.width), height: CGFloat(node.height))
        .clipShape(shape)
        .overlay(shape.strokeBorder(tint.opacity(node.tint == nil ? 0.5 : 1), lineWidth: CanvasMetrics.borderWidth))
        .overlay {
            if isSelected {
                shape.stroke(Color.accentColor, lineWidth: CanvasMetrics.selectionWidth(zoom: zoom))
            }
        }
        .overlay(alignment: .topLeading) {
            if let label, !label.isEmpty {
                let height = CanvasMetrics.groupLabelHeight(zoom: zoom)
                Text(label)
                    .font(.system(size: CanvasMetrics.groupLabelSize(zoom: zoom), weight: .semibold))
                    .foregroundStyle(node.tint.map { AnyShapeStyle($0) } ?? AnyShapeStyle(.secondary))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(width: CGFloat(node.width), height: height, alignment: .bottomLeading)
                    .offset(y: -height)
            }
        }
        .task(id: Reload(url: background?.url, generation: generation)) {
            guard let url = background?.url else {
                image = nil
                return
            }
            let loaded = await EmbedImageLoader.shared.image(at: url)
            guard !Task.isCancelled else { return }
            image = loaded
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(node.accessibilityTitle)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// An exported picture's privacy mode hides text, not pictures.
    private func backgroundImage(_ image: LoadedImage) -> some View {
        styledBackground(image)
            .unredacted()
    }

    @ViewBuilder
    private func styledBackground(_ image: LoadedImage) -> some View {
        switch backgroundStyle {
        case .cover:
            EmbedPicture(image: image)
                .aspectRatio(image.naturalSize, contentMode: .fill)
                .frame(width: CGFloat(node.width), height: CGFloat(node.height))
        case .ratio:
            EmbedPicture(image: image)
                .aspectRatio(image.naturalSize, contentMode: .fit)
                .frame(width: CGFloat(node.width), height: CGFloat(node.height))
        case .repeat:
            Image(nsImage: image.image)
                .resizable(resizingMode: .tile)
                .frame(width: CGFloat(node.width), height: CGFloat(node.height))
        }
    }
}
