import SwiftUI
import VaultKit

/// View › Show Base Source (⇧⌘E): the `.base` file as YAML in the source editor, as a note's Markdown shows. It
/// saves as you type, and the table reads the file again when the source closes.
struct BaseSourceView: View {
    let document: BaseDocument
    let vault: VaultModel
    @State private var openError: String?
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        Group {
            if let session = document.sourceSession {
                SourceEditor(session: session)
            } else if let openError {
                ContentUnavailableView("Can't Show the Source", systemImage: "doc.text", description: Text(openError))
            } else {
                ProgressView()
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
        .task(id: document.item.path) {
            do {
                try document.openSource()
            } catch {
                openError = error.localizedDescription
            }
            // Typing goes on the window's undo stack, where the base's own steps would restore bytes the file no
            // longer has.
            undoManager?.removeAllActions(withTarget: document)
        }
        .onDisappear {
            vault.closeBaseSource()
            // The text view goes away with its typing on the window's stack.
            undoManager?.removeAllActions()
        }
    }
}

private struct SourceEditor: View {
    @Bindable var session: NoteSession
    /// The editor takes the keyboard once, when the source shows.
    @State private var takesFocus = true

    var body: some View {
        MarkdownEditor(
            text: $session.text, isComposing: $session.isComposing, takesFocus: takesFocus, onFocus: { takesFocus = false },
            session: session, editsYAML: true
        )
            .safeAreaInset(edge: .top) {
                if let saveError = session.saveError {
                    Label("Couldn't save: \(saveError)", systemImage: "exclamationmark.triangle.fill")
                        .padding(12)
                        .glassEffect(in: .rect(cornerRadius: 14))
                        .padding(.horizontal)
                } else if session.hasConflict {
                    HStack(spacing: 12) {
                        Label("The base changed on disk while you were editing it.", systemImage: "exclamationmark.triangle.fill")
                        Spacer()
                        Button("Use Version on Disk") { session.useVersionOnDisk() }
                        Button("Keep Mine") { session.keepMyVersion() }
                            .buttonStyle(.borderedProminent)
                    }
                    .padding(12)
                    .glassEffect(in: .rect(cornerRadius: 14))
                    .padding(.horizontal)
                }
            }
            // The source saves as you type, so the table would show this problem once the source closes.
            .safeAreaInset(edge: .bottom) {
                if let problem = Self.problem(in: session.text) {
                    Label(problem, systemImage: "exclamationmark.triangle.fill")
                        .font(.callout)
                        .padding(12)
                        .glassEffect(in: .rect(cornerRadius: 14))
                        .padding([.horizontal, .bottom])
                }
            }
    }

    private static func problem(in yaml: String) -> String? {
        do {
            _ = try BaseFile.parse(yaml)
            return nil
        } catch {
            return error.message
        }
    }
}
