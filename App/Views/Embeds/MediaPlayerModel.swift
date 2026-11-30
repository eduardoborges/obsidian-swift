import AVFoundation
import AppKit
import VaultKit

/// What AVFoundation can do with a media file.
enum MediaPlayback: Equatable {
    case loading
    /// A picture, at the size it shows at, with the track's rotation applied.
    case video(CGSize)
    case audio
    /// AVFoundation can't open the file, as with MKV, most WebM and some Ogg files.
    case unplayable

    var isVideo: Bool {
        if case .video = self { true } else { false }
    }
}

/// One video or audio file on screen, in its own pane or embedded in a note. Nothing plays until asked, and
/// playback pauses when the view hides or goes away.
@Observable
final class MediaPlayerModel {
    let file: VaultItem
    private(set) var playback = MediaPlayback.loading
    private(set) var player: AVPlayer?
    private(set) var isPlaying = false
    /// In seconds.
    private(set) var currentTime: Double = 0
    /// In seconds, zero until the file says.
    private(set) var duration: Double = 0

    @ObservationIgnored private var modified: Date?
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []
    @ObservationIgnored nonisolated(unsafe) private var timeObserver: Any?
    @ObservationIgnored nonisolated(unsafe) private var observedPlayer: AVPlayer?

    init(file: VaultItem) {
        self.file = file
        #if DEBUG
        EditorDriver.mediaPlayers.add(self)
        #endif
    }

    deinit {
        if let timeObserver {
            observedPlayer?.removeTimeObserver(timeObserver)
        }
    }

    /// Asks AVFoundation whether it can play the file, and makes a player when it can. Runs again when the file's
    /// modification date changes. The vault's index changes with every save of a note, so most calls find the
    /// same date and leave playback alone.
    func load() async {
        let url = file.url
        let modified = (try? FileManager.default.attributesOfItem(atPath: url.path(percentEncoded: false)))?[.modificationDate] as? Date
        if playback != .loading, modified == self.modified { return }

        let asset = AVURLAsset(url: url)
        let result = await Self.playback(of: asset)
        let duration = result == .unplayable ? 0 : await Self.duration(of: asset)
        // The view went away, or the file changed again and a newer load took over.
        guard !Task.isCancelled else { return }

        stopObserving()
        player?.pause()
        self.modified = modified
        self.duration = duration
        currentTime = 0
        isPlaying = false
        playback = result
        guard result != .unplayable else {
            player = nil
            return
        }
        let player = AVPlayer(playerItem: AVPlayerItem(asset: asset))
        player.actionAtItemEnd = .pause
        observe(player)
        self.player = player
    }

    private static func duration(of asset: AVURLAsset) async -> Double {
        guard let seconds = try? await asset.load(.duration).seconds, seconds.isFinite else { return 0 }
        return seconds
    }

    private static func playback(of asset: AVURLAsset) async -> MediaPlayback {
        do {
            guard try await asset.load(.isPlayable) else { return .unplayable }
            if let track = try await asset.loadTracks(withMediaType: .video).first {
                let (size, transform) = try await track.load(.naturalSize, .preferredTransform)
                let shown = size.applying(transform)
                guard shown.width != 0, shown.height != 0 else { return .audio }
                return .video(CGSize(width: abs(shown.width), height: abs(shown.height)))
            }
            return try await asset.loadTracks(withMediaType: .audio).isEmpty ? .unplayable : .audio
        } catch {
            return .unplayable
        }
    }

    private func observe(_ player: AVPlayer) {
        // KVO calls back on whatever thread changed the value.
        observations = [
            player.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] player, _ in
                let isPlaying = player.timeControlStatus != .paused
                Task { @MainActor in self?.isPlaying = isPlaying }
            },
            // A file AVFoundation said it could play can still fail once it's read, as some WebM files do.
            player.observe(\.currentItem?.status, options: [.new]) { [weak self] player, _ in
                guard player.currentItem?.status == .failed else { return }
                Task { @MainActor in self?.playback = .unplayable }
            },
        ]
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 4), queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                self?.currentTime = time.seconds.isFinite ? time.seconds : 0
            }
        }
        observedPlayer = player
    }

    private func stopObserving() {
        observations = []
        if let timeObserver {
            observedPlayer?.removeTimeObserver(timeObserver)
        }
        timeObserver = nil
        observedPlayer = nil
    }

    // MARK: Playback

    func togglePlayback() {
        guard let player else { return }
        if isPlaying {
            player.pause()
        } else {
            // From the start again once it reached the end.
            if duration > 0, currentTime >= duration - 0.05 {
                player.seek(to: .zero)
            }
            player.play()
        }
    }

    func pause() {
        player?.pause()
    }

    /// Moves to `seconds` from the start.
    func seek(to seconds: Double) {
        currentTime = seconds
        player?.seek(to: CMTime(seconds: seconds, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func openInDefaultApp() {
        NSWorkspace.shared.open(file.url)
    }
}
