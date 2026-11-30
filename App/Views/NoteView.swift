import SwiftUI
import VaultKit

struct NoteView: View {
    @Bindable var note: NoteSession
    let vault: VaultModel

    var body: some View {
        Group {
            switch vault.mode {
            case .source:
                MarkdownEditor(text: $note.text)
                    .ignoresSafeArea(edges: .top)
            case .reading:
                ReadingView(note: note, vault: vault)
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
        .safeAreaInset(edge: .top) {
            if note.hasConflict {
                ConflictBanner(note: note)
            } else if let saveError = note.saveError {
                Label("Couldn't save: \(saveError)", systemImage: "exclamationmark.triangle.fill")
                    .padding(12)
                    .glassEffect(in: .rect(cornerRadius: 14))
                    .padding(.horizontal)
            }
        }
        .id(note.item.path)
    }
}

/// Floats over the note when it changed on disk while it had unsaved edits.
private struct ConflictBanner: View {
    let note: NoteSession

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text("This note changed outside the app while you were editing it.")
            Spacer()
            Button("Use Version on Disk") { note.useVersionOnDisk() }
            Button("Keep Mine") { note.keepMyVersion() }
                .buttonStyle(.borderedProminent)
        }
        .padding(12)
        .glassEffect(in: .rect(cornerRadius: 16))
        .padding(.horizontal)
        .padding(.top, 8)
    }
}

struct AttachmentView: View {
    let item: VaultItem

    var body: some View {
        if let image = NSImage(contentsOf: item.url) {
            ScrollView([.horizontal, .vertical]) {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: image.size.width)
                    .padding(32)
            }
        } else {
            ContentUnavailableView(item.name, systemImage: "doc", description: Text("This file type can't be shown yet."))
        }
    }
}
