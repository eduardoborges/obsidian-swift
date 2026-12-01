import Foundation
import VaultKit

/// A suggestion for the cell being edited, with the text the cell holds once it's picked.
struct BaseCellSuggestion: Identifiable {
    let suggestion: LinkSuggestion
    let completedDraft: String
    var id: String { completedDraft }
}

/// Suggestions while a cell is edited, as Obsidian's property fields make them: notes after `[[` in a text or list
/// cell, and the vault's tags in a tags cell.
extension BaseDocument {
    func suggestions(for cell: Cell) -> [BaseCellSuggestion] {
        guard editing == cell, let catalog = completionCatalog?.catalog, let type = editingType(of: cell),
              let query = BaseCellCompletion.query(in: draft, type: type) else { return [] }
        let found = switch query {
        case .note(let text): catalog.files(matching: text, limit: 8)
        case .tag(let text): catalog.tags(matching: text, excludingNote: cell.path, limit: 8)
        }
        return found.map { suggestion in
            let completion = BaseCellCompletion.completion(for: suggestion, resolver: vault.resolver)
            return BaseCellSuggestion(suggestion: suggestion, completedDraft: BaseCellCompletion.completing(draft, type: type, with: completion))
        }
    }

    /// Reads the vault's notes and tags for the suggestions when a cell that can have them starts editing, unless
    /// the vault hasn't changed since the last time.
    func loadSuggestions() async {
        guard let cell = editing, [.text, .list, .tags].contains(editingType(of: cell) ?? .text), let root = vault.root else { return }
        let generation = vault.indexGeneration
        guard completionCatalog?.generation != generation else { return }
        let files = vault.tree.allFiles
        let entries = await vault.index.allEntries
        let catalog = await Task.detached {
            LinkCompletionCatalog(files: files, metadata: entries.compactMapValues(\.metadata), excluded: AppSettings(vault: root).excludedFiles)
        }.value
        completionCatalog = (generation, catalog)
    }
}
