import SwiftUI
import VaultKit

/// An image on its own line: as wide as its size or its file says, up to the readable width. A click opens it,
/// in the app for a vault file and in the browser for a web image.
struct EmbedImageView: View {
    enum Source {
        case file(EmbedRequest)
        case web(URL, embed: Embed, context: BlockContext)
    }

    let source: Source
    @Environment(\.openURL) private var openURL
    @Environment(\.typography) private var typography
    @State private var phase = Phase.loading

    init(request: EmbedRequest) {
        source = .file(request)
    }

    init(webImage url: URL, embed: Embed, context: BlockContext) {
        source = .web(url, embed: embed, context: context)
    }

    private enum Phase {
        case loading
        case loaded(LoadedImage)
        case failed
    }

    /// The index's generation goes up when a file in the vault changes, so an edited image loads again.
    private struct Reload: Hashable {
        let location: ImageLocation
        let generation: Int
    }

    var body: some View {
        content
            .task(id: reload) {
                let image = await EmbedImageLoader.shared.image(at: reload.location)
                guard !Task.isCancelled else { return }
                phase = image.map(Phase.loaded) ?? .failed
            }
            // A note changed on disk can put another embed in this view. A new generation alone keeps the
            // picture on screen while it reloads.
            .onChange(of: reload.location) {
                phase = .loading
            }
    }

    private var reload: Reload {
        switch source {
        case .file(let request): Reload(location: .file(request.file.url), generation: request.context.vault?.indexGeneration ?? 0)
        case .web(let url, _, _): Reload(location: .web(url), generation: 0)
        }
    }

    private var embed: Embed {
        switch source {
        case .file(let request): request.embed
        case .web(_, let embed, _): embed
        }
    }

    @ViewBuilder
    private var content: some View {
        switch (phase, source) {
        case (.loading, _):
            ProgressView()
                .controlSize(.small)
                .frame(height: 32)
        case (.loaded(let image), .file(let request)):
            picture(image)
                .help("Open “\(request.file.url.lastPathComponent)”")
                .contextMenu { EmbedFileMenu(request: request) }
        case (.loaded(let image), .web(let url, _, _)) where url.isDataURI:
            // The image is in the note itself, so there's nothing to open.
            sized(image)
                .accessibilityElement()
                .accessibilityLabel(label)
                .accessibilityAddTraits(.isImage)
        case (.loaded(let image), .web(let url, _, _)):
            picture(image)
                .help("Open \(url.host() ?? "the image") in the browser")
                .contextMenu { Button("Open in Browser") { openURL(url) } }
        case (.failed, .file(let request)):
            // The app's own viewer would fail on the same bytes.
            EmbedFileChip(
                request: request,
                systemImage: "photo.badge.exclamationmark",
                help: "This image can't be shown here. Click to open it in its default app.",
                action: request.openInDefaultApp
            )
        case (.failed, .web(let url, _, _)) where url.isDataURI:
            Label("This image can't be shown", systemImage: "photo.badge.exclamationmark")
                .foregroundStyle(.secondary)
        case (.failed, .web(let url, let embed, let context)):
            // A link, since there's no file to show in a chip.
            Text(InlineText.attributed([InlineRun(text: embed.displayText, kind: .embed(embed))], context: context, typography: typography))
                .help(url.isInsecureWebAddress
                      ? "Couldn't load the image from \(url.host() ?? "the web"). The app can't load most http addresses, since the connection isn't secure. Click to open it in the browser."
                      : "Couldn't load the image from \(url.host() ?? "the web"). Click to open it in the browser.")
        }
    }

    private func picture(_ image: LoadedImage) -> some View {
        Button(action: open) {
            sized(image)
        }
        .buttonStyle(.plain)
        .pointerStyle(.link)
        .accessibilityLabel(label)
        .accessibilityAddTraits(.isImage)
    }

    private func sized(_ image: LoadedImage) -> some View {
        let size = EmbedSize.displaySize(natural: image.naturalSize, requested: embed.size, maxWidth: Typography.readableWidth)
        return EmbedPicture(image: image)
            .aspectRatio(size.width / size.height, contentMode: .fit)
            .frame(maxWidth: size.width)
            .clipShape(.rect(cornerRadius: size.width > 96 ? 8 : 2))
    }

    /// A `data:` image without alt text has no name.
    private var label: String {
        embed.displayText.isEmpty ? "Image" : embed.displayText
    }

    private func open() {
        switch source {
        case .file(let request): request.open()
        case .web(let url, _, _): openURL(url)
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

/// Plays a GIF, since `Image` shows only its first frame. It stays on that frame when the Accessibility
/// setting for animated images turns autoplay off.
struct AnimatedImage: NSViewRepresentable {
    let image: NSImage

    func makeNSView(context: Context) -> NSImageView {
        let view = PassiveImageView()
        view.imageScaling = .scaleAxesIndependently
        view.setAccessibilityElement(false)
        return view
    }

    func updateNSView(_ view: NSImageView, context: Context) {
        view.animates = context.environment.accessibilityPlayAnimatedImages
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
