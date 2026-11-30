import SwiftUI
import VaultKit

extension FocusedValues {
    /// Set while a video or audio file shows in its own pane, or while an embedded one has the keyboard.
    @Entry var mediaPlayer: MediaPlayerModel?
}

/// File › Open in Default App and Show in Finder, for an attachment open in the window: a PDF, an image, a video
/// or any other file that isn't a note, base or canvas. View › Play and Pause, for the video or audio on screen.
/// Space plays and pauses too, once the player has the keyboard.
struct AttachmentCommands: Commands {
    let vault: VaultModel
    @FocusedValue(\.mediaPlayer) private var media

    var body: some Commands {
        CommandGroup(after: .toolbar) {
            Section {
                Button(media?.isPlaying == true ? "Pause" : "Play") { media?.togglePlayback() }
                    .disabled(media?.player == nil)
            }
        }
        CommandGroup(after: .newItem) {
            Section {
                Button("Open in Default App") {
                    if let attachment { NSWorkspace.shared.open(attachment.url) }
                }
                .disabled(attachment == nil)
                Button("Show in Finder") {
                    if let attachment { NSWorkspace.shared.activateFileViewerSelecting([attachment.url]) }
                }
                .disabled(attachment == nil)
            }
        }
    }

    private var attachment: VaultItem? {
        guard let item = vault.selectedItem, item.kind == .attachment else { return nil }
        return item
    }
}
