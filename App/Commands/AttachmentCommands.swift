import SwiftUI
import VaultKit

/// File › Open in Default App and Show in Finder, for an attachment open in the window: a PDF, an image, a video
/// or any other file that isn't a note, base or canvas.
struct AttachmentCommands: Commands {
    let vault: VaultModel

    var body: some Commands {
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
