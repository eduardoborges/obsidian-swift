import SwiftUI
import VaultKit

/// A file the app has no viewer for, or one its viewer can't read, with ways to open it elsewhere.
struct AttachmentUnavailableView: View {
    let item: VaultItem
    var message = "Obsidian Swift can't show this kind of file."

    var body: some View {
        ContentUnavailableView {
            Label(item.name, systemImage: EmbedKind(file: item).symbol)
        } description: {
            Text(message)
        } actions: {
            Button("Open in Default App") { NSWorkspace.shared.open(item.url) }
                .buttonStyle(.glassProminent)
                .help("Open “\(item.name)” in the app the system uses for it")
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
                .help("Show “\(item.name)” in a Finder window")
        }
    }
}
