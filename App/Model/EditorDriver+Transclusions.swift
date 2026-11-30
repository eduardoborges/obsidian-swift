#if DEBUG
import AppKit
import VaultKit

/// Steps for embedded notes and query blocks, in reading view or the editor. `transclusions` prints a
/// `drive=transclusion` line for each embedded note on screen, nested ones included: its header, how deep it sits and
/// what it shows (`blocks=N`, `empty`, `missing`, `failed`, `loading`, or `loop` and `deep` where the chain stopped).
/// `queries` prints a `drive=query` line for each ```query block on screen, with its result count and the paths of
/// the first files it found, or `empty` and `searching`.
extension EditorDriver {
    /// The embedded notes on screen. Weak, so an embed that scrolls away or closes drops out.
    static let embeddedNotes = NSHashTable<NoteEmbedModel>.weakObjects()

    static func track(_ model: NoteEmbedModel) {
        embeddedNotes.add(model)
    }

    /// The query blocks on screen.
    static let queryBlocks = NSHashTable<QueryBlockModel>.weakObjects()

    static func track(_ model: QueryBlockModel) {
        queryBlocks.add(model)
    }

    static func driveTransclusions(_ command: String) async -> Bool {
        // Embeds read their notes and blocks search in the background once they show, and nested ones after that.
        try? await Task.sleep(for: .milliseconds(500))
        if command == "queries" {
            printQueries()
            return true
        }
        guard command == "transclusions" else { return false }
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

    private static func printQueries() {
        let lines = queryBlocks.allObjects.map { model -> String in
            let found = switch (model.isEmptyQuery, model.results) {
            case (true, _): "empty"
            case (false, nil): "searching"
            case (false, let results?): "results=\(results.count) \(results.prefix(5).map(\.item.path).joined(separator: ", "))"
            }
            return "drive=query \(model.query.trimmingCharacters(in: .whitespacesAndNewlines).debugDescription) \(found)"
        }
        for line in lines.sorted() {
            print(line)
        }
        if lines.isEmpty { print("drive=query none") }
    }
}
#endif
