import SwiftUI
import VaultKit

extension FocusedValues {
    /// Set while a video or audio file shows in its own pane, or while an embedded one has the keyboard.
    @Entry var mediaPlayer: MediaPlayerModel?
}

/// File › Open in Default App and Show in Finder, for the file or folder selected in the sidebar. A folder only
/// shows in Finder. View › Play and Pause, for the video or audio on screen.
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
                    if let item = selected { vault.openInDefaultApp(item) }
                }
                .disabled(selected == nil || selected?.kind == .folder)
                Button("Show in Finder") {
                    if let item = selected { vault.showInFinder(item) }
                }
                .disabled(selected == nil)
            }
        }
    }

    /// The quick switcher covers the sidebar, so its selection can't be acted on.
    private var selected: VaultItem? {
        vault.isShowingQuickOpen ? nil : vault.selectedItem
    }
}
