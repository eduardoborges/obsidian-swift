import AppKit
import PDFKit
import SwiftUI
import VaultKit

extension EnvironmentValues {
    /// Set while views are drawn into a picture, as Export as Image does. The picture is drawn in one pass, so it
    /// can't show a scroll view's content, AppKit views or anything that loads after a view appears. Views with
    /// any of those draw a still form instead.
    @Entry var rendersStill = false
}

/// What each card and group of a canvas shows in a picture, read ahead: a note's text, an image, a PDF's page.
struct CanvasStillContent {
    enum Card {
        case markdown([Block], notePath: String)
        case image(NSImage)
        case pdfPage(NSImage)
        case canvas(CanvasScene)
        case chip(name: String, kind: String, symbol: String, isMissing: Bool)
        case page(title: String?, address: String)
        case unknown(type: String)
    }

    var cards: [String: Card] = [:]
    /// Group backgrounds, by the group's id.
    var backgrounds: [String: LoadedImage] = [:]

    /// Reads what `nodes` show, through the same loaders the board uses. A web page card shows the title the
    /// board already loaded, or the page's address, since a picture shouldn't wait on the network.
    static func load(_ nodes: [CanvasNode], viewer: CanvasViewer) async -> CanvasStillContent {
        var content = CanvasStillContent()
        // The first node with an id is the one drawn, as on the board.
        var seen: Set<String> = []
        for node in nodes where seen.insert(node.id).inserted {
            switch node.content {
            case .text(let text):
                content.cards[node.id] = .markdown(viewer.blocks(forMarkdown: text), notePath: viewer.item.path)
            case .file(let path, let subpath):
                content.cards[node.id] = await fileCard(path: path, subpath: subpath, viewer: viewer)
            case .link(let address):
                let title = CanvasViewer.loadableURL(address).flatMap { WebPageMetadataLoader.shared.cachedMetadata(for: $0)?.title }
                content.cards[node.id] = .page(title: title, address: address)
            case .group(_, let background, _):
                guard let path = background, let file = viewer.file(atPath: path),
                      let image = await EmbedImageLoader.shared.image(at: file.url) else { continue }
                // A GIF plays in an AppKit view, which a picture can't draw, so it shows its first frame.
                content.backgrounds[node.id] = LoadedImage(image: image.image, naturalSize: image.naturalSize, isAnimated: false)
            case .unknown(let type):
                content.cards[node.id] = .unknown(type: type)
            }
        }
        return content
    }

    private static func fileCard(path: String, subpath: String?, viewer: CanvasViewer) async -> Card {
        guard let file = viewer.file(atPath: path) else {
            return .chip(name: path, kind: "Missing file", symbol: "questionmark.folder", isMissing: true)
        }
        let name = file.url.lastPathComponent
        let kind = EmbedKind(file: file)
        switch kind {
        case .note:
            guard let text = await viewer.text(of: file) else {
                return .chip(name: name, kind: "Can't read this note", symbol: "doc.badge.ellipsis", isMissing: true)
            }
            let blocks = viewer.blocks(ofNote: file.path, text: text)
            return .markdown(section(of: blocks, subpath: subpath, in: text), notePath: file.path)
        case .image:
            guard let image = await EmbedImageLoader.shared.image(at: file.url) else {
                return .chip(name: name, kind: "This image can't be shown", symbol: "photo.badge.exclamationmark", isMissing: true)
            }
            return .image(image.image)
        case .pdf:
            let page = PDFSubpath(subpath.map(CanvasViewer.withoutHash) ?? "").page ?? 1
            guard let image = pdfPage(page, of: file.url) else { return .chip(name: name, kind: kind.title, symbol: kind.symbol, isMissing: false) }
            return .pdfPage(image)
        case .canvas:
            let url = file.url
            switch await Task.detached(operation: { LoadedCanvas(url) }).value {
            case .scene(let scene): return .canvas(scene)
            case .failure: return .chip(name: name, kind: kind.title, symbol: kind.symbol, isMissing: true)
            }
        default:
            return .chip(name: name, kind: kind.title, symbol: kind.symbol, isMissing: false)
        }
    }

    /// The part of a note the board scrolls a card to, from its heading or block to the end, since a picture can't
    /// scroll.
    static func section(of blocks: [Block], subpath: String?, in text: String) -> [Block] {
        switch CanvasNoteContent.anchor(for: subpath, in: text) {
        case .heading(let heading):
            let id = HeadingID(heading)
            let start = blocks.firstIndex { block in
                if case .heading(_, let runs) = block { HeadingID(runs.plainText) == id } else { false }
            }
            return start.map { Array(blocks[$0...]) } ?? blocks
        case .block(let index):
            return blocks.indices.contains(index) ? Array(blocks[index...]) : blocks
        case nil:
            return blocks
        }
    }

    /// Page `number` of the PDF as an image 1200 points on its long side, counting from 1. A number past the last
    /// page gives the last one.
    private static func pdfPage(_ number: Int, of url: URL) -> NSImage? {
        guard let document = PDFDocument(url: url), document.pageCount > 0,
              let page = document.page(at: min(max(number, 1), document.pageCount) - 1) else { return nil }
        let bounds = page.bounds(for: .cropBox)
        let side: CGFloat = 1200
        let scale = side / max(bounds.width, bounds.height, 1)
        return page.thumbnail(of: CGSize(width: bounds.width * scale, height: bounds.height * scale), for: .cropBox)
    }
}

/// A canvas laid out as the board draws it at `viewport`, for a picture: groups, connections and every card with
/// what it holds, nothing selected and no grid. With `hidesText`, every word on it becomes a gray bar, as
/// Obsidian's privacy mode hides the text, while images and the shapes stay.
struct CanvasStillBoard: View {
    let scene: CanvasScene
    let content: CanvasStillContent
    let viewport: CanvasViewport
    let size: CGSize
    let hidesText: Bool
    let vault: VaultModel

    var body: some View {
        let rect = viewport.visibleRect(in: size)
        // A node whose id another took first isn't drawn twice, as on the board: views need unique ids.
        var seen: Set<String> = []
        let nodes = scene.nodes(in: rect).filter { seen.insert($0.id).inserted }
        ZStack(alignment: .topLeading) {
            CanvasMetrics.background
            CanvasNodeLayer(nodes: nodes.filter(\.isGroup), viewport: viewport, size: size) { group in
                if case .group(let label, _, let style) = group.content {
                    CanvasGroupView(
                        node: group,
                        label: label,
                        background: nil,
                        backgroundStyle: style ?? .cover,
                        zoom: viewport.zoom,
                        isSelected: false,
                        generation: 0,
                        preloadedImage: content.backgrounds[group.id]
                    )
                }
            }
            CanvasEdgeLayer(edges: scene.edges(in: rect), outlines: [], selection: [], viewport: viewport)
            CanvasNodeLayer(nodes: nodes.filter { !$0.isGroup }, viewport: viewport, size: size) { card in
                CanvasStillCard(node: card, content: content.cards[card.id], vault: vault)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .clipped()
        .redacted(reason: hidesText ? .placeholder : [])
        .environment(\.rendersStill, true)
    }
}

/// A card in a picture, with what it held when the picture was drawn.
private struct CanvasStillCard: View {
    let node: CanvasNode
    let content: CanvasStillContent.Card?
    let vault: VaultModel
    @Environment(\.typography) private var typography

    var body: some View {
        cardContent
            .modifier(CanvasCardChrome(node: node))
    }

    @ViewBuilder
    private var cardContent: some View {
        switch content {
        case .markdown(let blocks, let notePath):
            BlockStack(blocks: blocks, context: BlockContext(resolver: vault.resolver, notePath: notePath, vault: vault))
                .font(.system(size: typography.bodySize))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
                // Without the minimums, a note taller than its card would grow this frame and the chrome would
                // center it, cutting off its top. This way it runs off the bottom, as on the board.
                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
        case .image(let image):
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .unredacted()
        case .pdfPage(let image):
            // A page is mostly text, so privacy mode hides it.
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        case .canvas(let scene):
            CanvasShapesThumbnail(scene: scene)
        case .chip(let name, let kind, let symbol, let isMissing):
            CanvasFileChip(name: name, kind: kind, symbol: symbol, isMissing: isMissing)
        case .page(let title, let address):
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "globe")
                        .font(.system(size: 18))
                        .foregroundStyle(.secondary)
                        .frame(width: 22, height: 22)
                    Text(title ?? URL(string: address)?.host() ?? address)
                        .font(.system(size: 17, weight: .semibold))
                        .lineLimit(3)
                }
                Text(address)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .truncationMode(.middle)
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        case .unknown(let type):
            CanvasUnknownContent(type: type)
        case nil:
            Color.clear
        }
    }
}

/// An embed inside a card's text, in a picture: the file's icon and name, since the file can't load in time.
struct EmbedStillChip: View {
    let embed: Embed

    var body: some View {
        Label {
            Text(embed.displayText.isEmpty ? embed.kind.title : embed.displayText)
                .lineLimit(1)
        } icon: {
            Image(systemName: embed.kind.symbol)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 10))
    }
}

/// A canvas exported as a PNG.
struct CanvasPicture {
    let image: CGImage
    let png: Data
    let export: CanvasImageExport

    var pixelSize: CGSize {
        CGSize(width: image.width, height: image.height)
    }
}

/// Export as Image: what each choice draws, and the drawing itself.
@MainActor
enum CanvasPictureRenderer {
    /// The export of `area` at `scale` pixels per point, `nil` for a canvas with nothing to export.
    static func export(_ area: CanvasImageExport.Area, scale: CGFloat, viewer: CanvasViewer) -> CanvasImageExport? {
        guard let scene = viewer.scene else { return nil }
        switch area {
        case .wholeCanvas:
            // Labels sit above their cards and groups, outside the nodes' frames, and a connection's label can be
            // wider than the cards it joins.
            let labels = scene.nodes.compactMap { CanvasMetrics.labelFrame(of: $0, zoom: 1) }
                + scene.edges.compactMap(CanvasEdgeLayer.labelFrame)
            let drawn = labels.reduce(scene.bounds) { $0?.union($1) }
            return .wholeCanvas(drawn: drawn, scale: scale)
        case .visibleArea:
            guard viewer.size.width > 0, viewer.size.height > 0, !scene.nodes.isEmpty else { return nil }
            return .visibleArea(of: viewer.viewport, in: viewer.size, scale: scale)
        }
    }

    /// Draws the export in the light or dark appearance. The whole canvas draws at 100%, and the visible area at
    /// the view's zoom, so labels and lines keep the sizes they have on screen at that zoom.
    static func render(
        _ export: CanvasImageExport, area: CanvasImageExport.Area, scene: CanvasScene, content: CanvasStillContent,
        hidesText: Bool, colorScheme: ColorScheme, vault: VaultModel, viewport: CanvasViewport
    ) -> CanvasPicture? {
        let zoom = area == .visibleArea ? viewport.zoom : 1
        let region = export.region
        let scale = export.pixelsPerUnit / zoom
        // The board covers the picture's whole pixels. SwiftUI rounds its edges to the nearest pixel, so a leftover
        // fraction would leave a row unpainted.
        let size = CGSize(width: export.pixelSize.width / scale, height: export.pixelSize.height / scale)
        let board = CanvasStillBoard(
            scene: scene,
            content: content,
            viewport: CanvasViewport(center: CGPoint(x: region.midX, y: region.midY), zoom: zoom),
            size: size,
            hidesText: hidesText,
            vault: vault
        )
        .environment(\.colorScheme, colorScheme)
        .environment(\.typography, vault.typography)
        let renderer = ImageRenderer(content: board)
        renderer.proposedSize = ProposedViewSize(size)
        renderer.scale = scale
        renderer.isOpaque = true
        var image: CGImage?
        // Colors that come from AppKit, like the board's, take the appearance that's current while they draw.
        NSAppearance(named: colorScheme == .dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
            image = renderer.cgImage
        }
        // ImageRenderer rounds the image's size up, so a size a hair over a whole pixel gets an extra row that
        // nothing draws on and an opaque image fills with black.
        guard let image = image?.cropping(to: CGRect(origin: .zero, size: export.pixelSize)),
              let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { return nil }
        return CanvasPicture(image: image, png: png, export: export)
    }
}
