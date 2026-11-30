import SwiftUI
import VaultKit

/// An image on its own line: as wide as its size or its file says, up to the readable width. A click opens it.
struct EmbedImageView: View {
    let request: EmbedRequest
    @State private var phase = Phase.loading

    private enum Phase {
        case loading
        case loaded(LoadedImage)
        case failed
    }

    /// The index's generation goes up when a file in the vault changes, so an edited image loads again.
    private struct Reload: Hashable {
        let url: URL
        let generation: Int
    }

    var body: some View {
        content
            .task(id: Reload(url: request.file.url, generation: request.context.vault?.indexGeneration ?? 0)) {
                let image = await EmbedImageLoader.shared.image(at: request.file.url)
                phase = image.map(Phase.loaded) ?? .failed
            }
    }

    @ViewBuilder
    private var content: some View {
        switch phase {
        case .loading:
            ProgressView()
                .controlSize(.small)
                .frame(height: 32)
        case .loaded(let image):
            let size = EmbedSize.displaySize(natural: image.naturalSize, requested: request.embed.size, maxWidth: Typography.readableWidth)
            Button(action: request.open) {
                EmbedPicture(image: image)
                    .aspectRatio(size.width / size.height, contentMode: .fit)
                    .frame(maxWidth: size.width)
                    .clipShape(.rect(cornerRadius: size.width > 96 ? 8 : 2))
            }
            .buttonStyle(.plain)
            .pointerStyle(.link)
            .help("Open “\(request.file.url.lastPathComponent)”")
            .accessibilityLabel(request.embed.displayText)
            .accessibilityAddTraits(.isImage)
            .contextMenu { EmbedFileMenu(request: request) }
        case .failed:
            EmbedFileChip(request: request, systemImage: "photo.badge.exclamationmark", help: "This image can't be shown. Click to open the file.")
        }
    }
}

struct EmbedPicture: View {
    let image: LoadedImage

    var body: some View {
        if image.isAnimated {
            AnimatedImage(image: image.image)
        } else {
            Image(nsImage: image.image)
                .resizable()
                .interpolation(.high)
        }
    }
}

/// Plays a GIF, since `Image` shows only its first frame.
struct AnimatedImage: NSViewRepresentable {
    let image: NSImage

    func makeNSView(context: Context) -> NSImageView {
        let view = PassiveImageView()
        view.animates = true
        view.imageScaling = .scaleAxesIndependently
        view.setAccessibilityElement(false)
        return view
    }

    func updateNSView(_ view: NSImageView, context: Context) {
        if view.image !== image {
            view.image = image
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSImageView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: image.size)
    }
}

/// Leaves clicks to the button around it.
private final class PassiveImageView: NSImageView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
