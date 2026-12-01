import AVFoundation
import AVKit
import SwiftUI
import VaultKit

/// A video or audio file embedded in a note: a video with AVKit's controls, as wide as the note's text allows
/// and no taller than `maxVideoHeight`, or a compact audio player. Neither plays until asked. A file AVFoundation
/// can't open, like MKV, most WebM or some Ogg files, shows as a chip that opens it in its default app.
struct MediaEmbedView: View {
    let request: EmbedRequest

    /// Phone screen recordings are much taller than wide, and at the note's width one would fill several screens.
    static let maxVideoHeight: CGFloat = 540

    var body: some View {
        // Another file in the same place, as after an edit to the note, gets a player of its own.
        MediaEmbedContent(request: request)
            .id(request.file.url)
    }
}

private struct MediaEmbedContent: View {
    let request: EmbedRequest
    @Environment(\.embedFillsFrame) private var fillsFrame
    @State private var model: MediaPlayerModel

    init(request: EmbedRequest) {
        self.request = request
        _model = State(initialValue: MediaPlayerModel(file: request.file))
    }

    var body: some View {
        content
            .focusedValue(\.mediaPlayer, model)
            .task(id: request.context.vault?.indexGeneration ?? 0) {
                await model.load()
            }
            .onDisappear { model.pause() }
    }

    @ViewBuilder
    private var content: some View {
        switch model.playback {
        case .loading:
            ProgressView()
                .controlSize(.small)
                .frame(height: 32)
        case .video where fillsFrame:
            VideoPoster(model: model)
        case .video(let size):
            FittedMediaLayout(natural: size, maxHeight: MediaEmbedView.maxVideoHeight) {
                PlayerView(player: model.player, controls: .inline)
                    .clipShape(.rect(cornerRadius: 8))
            }
            .contextMenu { EmbedFileMenu(request: request) }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Video \(request.file.name)")
        case .audio where fillsFrame:
            // A click on a card leaves the keyboard with the board.
            AudioPlayerBar(model: model, title: request.file.name, takesKeyboard: false)
                .padding(8)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .audio:
            AudioPlayerBar(model: model, title: request.file.name)
                .frame(maxWidth: 480)
                .contextMenu { EmbedFileMenu(request: request) }
        case .unplayable where fillsFrame:
            // A click on a card selects it and a double-click opens the file, so this takes no click.
            Label("Can't play “\(request.file.name)”", systemImage: request.kind == .audio ? "speaker.slash" : "film")
                .foregroundStyle(.secondary)
                .padding(12)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .unplayable:
            EmbedFileChip(
                request: request,
                systemImage: request.kind == .audio ? "speaker.slash" : "film",
                help: "The app can't play this file. Click to open it in its default app.",
                action: request.openInDefaultApp
            )
        }
    }
}

/// A video or audio file opened on its own, filling the detail area.
struct MediaPane: View {
    let item: VaultItem
    let vault: VaultModel
    @State private var model: MediaPlayerModel

    init(item: VaultItem, vault: VaultModel) {
        self.item = item
        self.vault = vault
        _model = State(initialValue: MediaPlayerModel(file: item))
    }

    var body: some View {
        Group {
            switch model.playback {
            case .loading:
                ProgressView()
                    .controlSize(.small)
            case .video:
                PlayerView(player: model.player, controls: .floating, takesFocus: vault.pendingFocus == item.path) {
                    if vault.pendingFocus == item.path {
                        vault.pendingFocus = nil
                    }
                }
                .background(.black, ignoresSafeAreaEdges: [])
                .accessibilityLabel("Video \(item.name)")
            case .audio:
                VStack(spacing: 16) {
                    Image(systemName: "waveform")
                        .font(.system(size: 56))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    Text(item.name)
                        .font(.title2)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                    AudioPlayerBar(model: model, title: nil, takesFocus: vault.pendingFocus == item.path) {
                        vault.pendingFocus = nil
                    }
                    .frame(maxWidth: 420)
                }
                .padding(32)
            case .unplayable:
                AttachmentUnavailableView(
                    item: item,
                    message: "The app can't play this file. macOS plays MP4, MOV, M4A and Opus, but not MKV, most WebM or some Ogg files."
                )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .focusedSceneValue(\.mediaPlayer, model)
        .task(id: vault.indexGeneration) {
            await model.load()
            // The video player and the audio bar take the keyboard once they show.
            if vault.pendingFocus == item.path, model.playback == .unplayable {
                vault.pendingFocus = nil
            }
        }
        .onDisappear { model.pause() }
    }
}

/// AVKit's player view, which never starts on its own and pauses when it hides, as when the editor shows the
/// embed's Markdown or scrolls it out of sight. With `takesFocus`, it takes the keyboard once it's in a window,
/// so Space plays the video, and calls `onFocus`.
struct PlayerView: NSViewRepresentable {
    let player: AVPlayer?
    let controls: AVPlayerViewControlsStyle
    var takesFocus = false
    var onFocus: () -> Void = {}

    func makeNSView(context: Context) -> PausingPlayerView {
        let view = PausingPlayerView()
        view.controlsStyle = controls
        view.showsFullScreenToggleButton = true
        view.allowsPictureInPicturePlayback = true
        view.videoGravity = .resizeAspect
        return view
    }

    func updateNSView(_ view: PausingPlayerView, context: Context) {
        if view.player !== player {
            view.player = player
        }
        if takesFocus {
            let onFocus = onFocus
            DispatchQueue.main.async {
                if view.window?.makeFirstResponder(view) == true {
                    onFocus()
                }
            }
        }
    }

    static func dismantleNSView(_ view: PausingPlayerView, coordinator: ()) {
        view.player?.pause()
    }
}

final class PausingPlayerView: AVPlayerView {
    override func viewDidHide() {
        super.viewDidHide()
        player?.pause()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            player?.pause()
        }
    }
}

/// Play and pause, the time played, a scrubber and the time left. A click on it gives it the keyboard, and
/// Space then plays and pauses. Built from SwiftUI controls, so it also scales with a canvas card.
struct AudioPlayerBar: View {
    let model: MediaPlayerModel
    /// The file's name, shown in an embed. The audio pane shows it above the bar.
    let title: String?
    /// Whether a click on it gives it the keyboard.
    var takesKeyboard = true
    /// Takes the keyboard as it shows, and calls `onFocus`.
    var takesFocus = false
    var onFocus: () -> Void = {}
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 10) {
            Button(model.isPlaying ? "Pause" : "Play", systemImage: model.isPlaying ? "pause.fill" : "play.fill") {
                // A borderless button doesn't take the keyboard, so without this Space would go to the note.
                if takesKeyboard { isFocused = true }
                model.togglePlayback()
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .controlSize(.large)
            .frame(width: 24)
            .help(model.isPlaying ? "Pause" : "Play")
            .disabled(model.player == nil)
            VStack(alignment: .leading, spacing: 2) {
                if let title {
                    Text(title)
                        .font(.callout)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                HStack(spacing: 8) {
                    Text(Self.time(model.currentTime))
                        .accessibilityHidden(true)
                    Slider(
                        value: Binding(get: { min(model.currentTime, model.duration) }, set: { model.seek(to: $0) }),
                        in: 0...max(model.duration, 0.1)
                    )
                    .controlSize(.small)
                    .accessibilityLabel("Playback position")
                    .accessibilityValue("\(Self.time(model.currentTime)) of \(Self.time(model.duration))")
                    .disabled(model.duration == 0)
                    Text("-" + Self.time(max(model.duration - model.currentTime, 0)))
                        .accessibilityHidden(true)
                }
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .glassEffect(.regular, in: .rect(cornerRadius: 14))
        .contentShape(.focusEffect, .rect(cornerRadius: 14))
        .focusable(takesKeyboard, interactions: .edit)
        .focused($isFocused)
        .onKeyPress(.space) {
            guard model.player != nil else { return .ignored }
            model.togglePlayback()
            return .handled
        }
        .onAppear {
            if takesFocus { isFocused = true }
        }
        .onChange(of: takesFocus) {
            if takesFocus { isFocused = true }
        }
        .onChange(of: isFocused) {
            if isFocused, takesFocus { onFocus() }
        }
        .background(PauseWhenHidden(pause: model.pause))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title.map { "Audio \($0)" } ?? "Audio")
    }

    /// `1:05`, or `1:02:05` past an hour.
    static func time(_ seconds: Double) -> String {
        let total = Int(seconds.isFinite ? max(seconds, 0).rounded() : 0)
        let (hours, minutes, rest) = (total / 3600, total / 60 % 60, total % 60)
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, rest)
            : String(format: "%d:%02d", minutes, rest)
    }
}

/// Pauses the audio when the view around it hides or leaves the window. A SwiftUI view in the editor stays in
/// place while its widget is hidden, so it doesn't disappear.
private struct PauseWhenHidden: NSViewRepresentable {
    let pause: () -> Void

    func makeNSView(context: Context) -> HideWatcher {
        HideWatcher()
    }

    func updateNSView(_ view: HideWatcher, context: Context) {
        view.onHide = pause
    }

    final class HideWatcher: NSView {
        var onHide: (() -> Void)?

        override func viewDidHide() {
            super.viewDidHide()
            onHide?()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil {
                onHide?()
            }
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

/// Lays a video out at its own size, shrunk to fit the width it's offered and `maxHeight`, keeping its ratio.
struct FittedMediaLayout: Layout {
    let natural: CGSize
    let maxHeight: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        fitted(width: proposal.width)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let size = fitted(width: bounds.width)
        for subview in subviews {
            subview.place(at: bounds.origin, proposal: ProposedViewSize(size))
        }
    }

    private func fitted(width: CGFloat?) -> CGSize {
        guard natural.width > 0, natural.height > 0 else { return CGSize(width: width ?? 0, height: 0) }
        let ratio = natural.height / natural.width
        var fitted = CGSize(width: min(natural.width, width ?? natural.width), height: 0)
        fitted.height = fitted.width * ratio
        if fitted.height > maxHeight {
            fitted = CGSize(width: maxHeight / ratio, height: maxHeight)
        }
        return CGSize(width: fitted.width.rounded(), height: fitted.height.rounded())
    }
}

/// A video's first frame with a play symbol, for a canvas card: the canvas scales its cards, which AVKit's view
/// wouldn't follow. A click on the card selects it and a double-click opens the video, so this takes no click.
private struct VideoPoster: View {
    let model: MediaPlayerModel
    @State private var poster: NSImage?

    var body: some View {
        ZStack {
            Color.black
            if let poster {
                Image(nsImage: poster)
                    .resizable()
                    .scaledToFit()
            }
            Image(systemName: "play.circle.fill")
                .font(.system(size: 44))
                .symbolRenderingMode(.palette)
                .foregroundStyle(.white, .black.opacity(0.5))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement()
        .accessibilityLabel("Video \(model.file.name)")
        .task(id: model.file.url) {
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: model.file.url))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 800, height: 800)
            if let (image, _) = try? await generator.image(at: .zero) {
                poster = NSImage(cgImage: image, size: .zero)
            }
        }
    }
}
