#if DEBUG
import AppKit
import VaultKit

/// Steps for embedded notes, in reading view or the editor. `transclusions` prints a `drive=transclusion` line for
/// each one on screen, nested ones included: its header, how deep it sits and what it shows (`blocks=N`, `empty`,
/// `missing`, `failed`, `loading`, or `loop` and `deep` where the chain stopped).
extension EditorDriver {
    /// The embedded notes on screen. Weak, so an embed that scrolls away or closes drops out.
    static let embeddedNotes = NSHashTable<NoteEmbedModel>.weakObjects()

    static func track(_ model: NoteEmbedModel) {
        embeddedNotes.add(model)
    }

    static func driveTransclusions(_ command: String) async -> Bool {
        guard command == "transclusions" else { return false }
        // Embeds read their notes in the background once they show, and nested ones after that.
        try? await Task.sleep(for: .milliseconds(500))
        let lines = embeddedNotes.allObjects.map { model -> String in
            let state = switch (model.step, model.phase) {
            case (.loop?, _): "loop"
            case (.tooDeep?, _): "deep"
            case (_, .loading): "loading"
            case (_, .shown(let blocks)) where blocks.isEmpty: "empty"
            case (_, .shown(let blocks)): "blocks=\(blocks.count)"
            case (_, .missing): "missing"
            case (_, .failed(let reason)): "failed \(reason)"
            }
            var depth = "-"
            if case .show(let chain)? = model.step {
                depth = String(chain.depth)
            }
            return "drive=transclusion \(model.title) depth=\(depth) \(state)"
        }
        for line in lines.sorted() {
            print(line)
        }
        if lines.isEmpty { print("drive=transclusion none") }
        return true
    }
}
#endif
