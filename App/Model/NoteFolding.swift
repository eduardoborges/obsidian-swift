import Foundation
import SwiftUI
import VaultKit

extension FocusedValues {
    /// Set while the editor or reading view shows a note, for the View menu's fold commands.
    @Entry var noteFolding: NoteFolding?
}

/// The headings and list items folded in a note, shared by the editor and reading view, and the fold commands of
/// whichever of them shows it. Folds are kept by the zero-based line they start on, with the note's number of lines
/// then: once the note has another number of lines, as after an edit in Obsidian, the folds no longer apply.
///
/// Like Obsidian, which keeps its folds outside the vault, this keeps them in the app's defaults under the vault's
/// folder and the note's path, so a note opens folded as it was left. Callouts aren't kept: their `+` or `-` says
/// how each one opens.
@MainActor
final class NoteFolding {
    let path: String
    private weak var vault: VaultModel?
    private(set) var lines: [Int]
    private(set) var lineCount: Int

    /// Set by the view that shows the note: Toggle Fold, at the caret, and Fold All Headings and Lists and Unfold All.
    var toggleAtCaret: (() -> Void)?
    var foldAll: (() -> Void)?
    var unfoldAll: (() -> Void)?

    init(path: String, vault: VaultModel) {
        self.path = path
        self.vault = vault
        let stored = vault.keepsWorkspace ? vault.root.flatMap { FoldStore.folds(for: path, in: $0) } : nil
        lines = stored?.lines ?? []
        lineCount = stored?.lineCount ?? 0
    }

    /// The folded lines, or none once the note has another number of lines than when they were folded.
    func lines(for text: NSString) -> [Int] {
        lines.isEmpty || NoteLines.count(in: text) != lineCount ? [] : lines
    }

    func update(lines: [Int], in text: NSString) {
        let count = NoteLines.count(in: text)
        guard lines != self.lines || count != lineCount else { return }
        self.lines = lines
        lineCount = count
        // A window `Snapshot` set up reads and changes nothing that's stored, as with the workspace.
        guard let vault, vault.keepsWorkspace, let root = vault.root else { return }
        FoldStore.store(lines, lineCount: count, for: path, in: root)
    }
}

/// Each vault's folds, by note path, in the user defaults under the vault folder's path.
enum FoldStore {
    private static let key = "folds"

    static func folds(for path: String, in vault: URL) -> (lines: [Int], lineCount: Int)? {
        let byVault = UserDefaults.standard.dictionary(forKey: key)?[vault.path(percentEncoded: false)] as? [String: Any]
        guard let note = byVault?[path] as? [String: Any], let lines = note["lines"] as? [Int],
              let lineCount = note["lineCount"] as? Int else { return nil }
        return (lines, lineCount)
    }

    static func store(_ lines: [Int], lineCount: Int, for path: String, in vault: URL) {
        let defaults = UserDefaults.standard
        var all = defaults.dictionary(forKey: key) ?? [:]
        var byVault = all[vault.path(percentEncoded: false)] as? [String: Any] ?? [:]
        byVault[path] = lines.isEmpty ? nil : ["lines": lines, "lineCount": lineCount]
        all[vault.path(percentEncoded: false)] = byVault.isEmpty ? nil : byVault
        defaults.set(all, forKey: key)
    }
}
