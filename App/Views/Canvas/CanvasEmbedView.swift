import SwiftUI
import VaultKit

/// A canvas embedded in a note, `![[Plan.canvas]]`: its cards' shapes and colors and its connections, without
/// their text, as Obsidian shows one. A click opens the canvas. A size in the link (`|400` or `|400x300`) sets
/// the embed's width and height. Obsidian documents sizes for images only, so this is the app's own choice. In a
/// canvas's file card it fills the card, which names the file already, and takes no click: the board selects the
/// card and opens the file on a double-click.
struct CanvasEmbedView: View {
    let request: EmbedRequest
    @Environment(\.embedFillsFrame) private var fillsFrame
    @State private var scene: CanvasScene?
    @State private var failure: String?
    /// The file's date and size when it was last read, so a change elsewhere in the vault doesn't parse it again.
    @State private var loadedStamp: FileStamp?

    private struct Reload: Hashable {
        let url: URL
        let generation: Int
    }

    var body: some View {
        content
            .accessibilityLabel("Embedded canvas \(request.file.name)")
            .accessibilityValue(scene.map(Self.summary) ?? failure ?? "")
            .task(id: Reload(url: request.file.url, generation: request.context.vault?.indexGeneration ?? 0)) {
                await load()
            }
    }

    @ViewBuilder
    private var content: some View {
        if fillsFrame {
            // On a card, a click selects the card and a double-click opens the file, so this takes no click.
            drawing
                .accessibilityElement(children: .ignore)
        } else {
            Button(action: request.open) {
                VStack(alignment: .leading, spacing: 0) {
                    header
                    Divider()
                    drawing
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            // Reading view makes its text selectable, which would take the click on the canvas's name.
            .textSelection(.disabled)
            .frame(maxWidth: request.embed.size.map { CGFloat($0.width) } ?? .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.35), in: .rect(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.separator))
            .pointerStyle(.link)
            .help("Open “\(request.file.url.lastPathComponent)”")
            .contextMenu { EmbedFileMenu(request: request) }
            .accessibilityHint("Opens the canvas")
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: EmbedKind.canvas.symbol)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(request.file.name)
                .fontWeight(.semibold)
                .lineLimit(1)
            Spacer(minLength: 8)
            if let scene {
                Text(Self.summary(scene))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
        .font(.callout)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private var drawing: some View {
        if let failure {
            Label(failure, systemImage: "exclamationmark.triangle.fill")
                .font(.callout)
                .foregroundStyle(.orange)
                .padding(12)
        } else if fillsFrame {
            shapes
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ThumbnailLayout(content: scene?.bounds, height: request.embed.size?.height.map(CGFloat.init)) {
                shapes
            }
        }
    }

    @ViewBuilder
    private var shapes: some View {
        if let scene, scene.bounds != nil {
            CanvasShapesThumbnail(scene: scene)
        } else if scene != nil {
            Text("Empty canvas")
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            // Reading the file takes a moment. A spinner would only flash.
            Color.clear
        }
    }

    /// `12 cards, 3 groups`, for the header and VoiceOver.
    private static func summary(_ scene: CanvasScene) -> String {
        let groups = scene.nodes.filter(\.isGroup).count
        let cards = scene.nodes.count - groups
        let cardText = cards == 1 ? "1 card" : "\(cards) cards"
        switch groups {
        case 0: return cardText
        case 1: return "\(cardText), 1 group"
        default: return "\(cardText), \(groups) groups"
        }
    }

    private func load() async {
        let url = request.file.url
        let stamp = FileStamp(url)
        if let stamp, stamp == loadedStamp, scene != nil || failure != nil { return }
        let loaded = await Task.detached { LoadedCanvas(url) }.value
        guard !Task.isCancelled else { return }
        loadedStamp = stamp
        switch loaded {
        case .scene(let loaded):
            scene = loaded
            failure = nil
        case .failure(let message):
            scene = nil
            failure = message
        }
    }
}

/// A canvas file read and laid out for drawing, or why it couldn't be.
nonisolated enum LoadedCanvas: Sendable {
    case scene(CanvasScene)
    case failure(String)

    init(_ url: URL) {
        do {
            self = .scene(CanvasScene(try CanvasStore.load(url).canvas))
        } catch let error as CanvasError {
            self = .failure(error.description)
        } catch NoteStoreError.notUTF8 {
            self = .failure("The file isn't UTF-8 text.")
        } catch {
            self = .failure(error.localizedDescription)
        }
    }
}

/// A file's modification date and size, which change when anything writes to it.
struct FileStamp: Equatable {
    let modified: Date?
    let size: Int?

    init?(_ url: URL) {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path(percentEncoded: false)) else { return nil }
        modified = attributes[.modificationDate] as? Date
        size = (attributes[.size] as? NSNumber)?.intValue
    }
}

/// Every card, group and connection of a canvas scaled to fit the view, as shapes in their colors. Lines and
/// borders stay at least a point wide however small the canvas is drawn.
struct CanvasShapesThumbnail: View {
    let scene: CanvasScene

    var body: some View {
        Canvas { context, size in
            guard let content = scene.bounds else { return }
            let thumbnail = CanvasThumbnail(content: content, size: size)
            guard thumbnail.scale > 0 else { return }
            context.concatenate(thumbnail.transform)
            let borderWidth = max(CanvasMetrics.borderWidth, 1 / thumbnail.scale)
            CanvasShapes.drawGroups(scene.nodes.filter(\.isGroup), in: &context, lineWidth: borderWidth)
            CanvasShapes.drawEdges(scene.edges, in: &context, lineWidth: max(CanvasShapes.edgeWidth, 1 / thumbnail.scale))
            CanvasShapes.drawCards(scene.nodes.filter { !$0.isGroup }, in: &context, lineWidth: borderWidth)
        }
        .accessibilityHidden(true)
    }
}

/// As wide as it's offered, the note's column, and as tall as the canvas needs at that width, unless the link
/// sets a height.
private struct ThumbnailLayout: Layout {
    let content: CGRect?
    let height: CGFloat?

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let offered = proposal.width ?? Typography.readableWidth
        let width = offered.isFinite ? offered : Typography.readableWidth
        let natural = content.map { CanvasThumbnail.height(for: $0, width: width) } ?? CanvasThumbnail.minimumHeight
        return CGSize(width: width, height: height ?? natural)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for subview in subviews {
            subview.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
        }
    }
}
