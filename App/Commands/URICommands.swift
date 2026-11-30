import SwiftUI
import VaultKit

/// Obsidian Swift › obsidian:// Links: who opens `obsidian://` links on this Mac, and whether links may call
/// back the app that sent them. Development builds claim only `obsidian-swift://`, so they can't take
/// `obsidian://` from Obsidian.app.
struct URICommands: Commands {
    let vault: VaultModel
    @Bindable var links: ObsidianLinks

    var body: some Commands {
        CommandGroup(after: .appSettings) {
            Menu("obsidian:// Links") {
                if !links.claimsObsidianScheme {
                    Text("This build opens obsidian-swift:// links only")
                }
                Button("Open obsidian:// Links in Obsidian Swift") {
                    change { try await links.openObsidianLinksHere() }
                }
                .disabled(!links.claimsObsidianScheme || links.opensObsidianLinks)
                Button("Give obsidian:// Links Back to Obsidian") {
                    change { try await links.giveObsidianLinksBack() }
                }
                .disabled(!links.opensObsidianLinks)
                Divider()
                Toggle("Allow URI Callbacks", isOn: $links.allowsCallbacks)
            }
        }
    }

    private func change(_ action: @escaping () async throws -> Void) {
        Task {
            do {
                try await action()
            } catch {
                vault.errorMessage = "Couldn't change which app opens obsidian:// links: \(error.localizedDescription)"
            }
        }
    }
}
