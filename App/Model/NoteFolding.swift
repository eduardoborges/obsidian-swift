import Foundation
import SwiftUI
import VaultKit

extension FocusedValues {
    /// Set while the editor or reading view shows a note, for the View menu's fold commands.
    @Entry var noteFolding: NoteFolding?
}

/// What's folded in a note, shared by the editor and reading view, and the fold commands of whichever of them shows
/// it. Folds are kept by the zero-based line they start on, and move with the note's lines as it changes in the app.
/// The store keeps the note's number of lines with them: when a note has another number of lines the next time the
/// app reads its folds, as after an edit in Obsidian, they no longer apply.
///
/// Like Obsidian, which keeps its folds outside the vault, this keeps the folded headings and list items in the
/// app's defaults under the vault's folder and the note's path, so a note opens folded as it was left. Callouts
/// open as their `+` or `-` says each time the note opens, so their folds last only while it's open.
@MainActor
@Observable
final class NoteFolding {
    /// Where the folds are kept: the note's path, which a rename or move changes.
    @ObservationIgnored private let path: () -> String
    @ObservationIgnored private weak var vault: VaultModel?
    /// Whether the folds kept for the note were read, without which saving would forget them.
    @ObservationIgnored private let readsStore: Bool
    private var lines: [Int]
    /// Nil until a callout is folded or opened, and then every callout's fold is here.
    private var calloutLines: [Int]?
    private var lineCount: Int
    /// The text the folds were folded in. Nil until the folds read from the store, which keeps only the number of
    /// lines, are known to fit the note.
    @ObservationIgnored private var foldedText: String?
    /// The folds moved into the last other text they were asked about.
    @ObservationIgnored private var moved: (text: String, lines: [Int], callouts: [Int]?)?
    @ObservationIgnored private var cachedFoldable: (text: String, kinds: FoldRanges.Kinds, lines: [Int: FoldRanges.Fold.Kind])?

    /// Set by the view that shows the note: Toggle Fold, at the caret in the editor and on the first line on screen
    /// that folds in reading view, and Fold All Headings and Lists and Unfold All.
    @ObservationIgnored var toggleFold: (() -> Void)?
    @ObservationIgnored var foldAll: (() -> Void)?
    @ObservationIgnored var unfoldAll: (() -> Void)?

    convenience init(note: NoteSession, vault: VaultModel) {
        self.init(path: { note.item.path }, vault: vault)
    }

    /// Folds kept under `path`, as a canvas card's are kept under the canvas's path and the card's id.
    init(path: @escaping () -> String, vault: VaultModel) {
        self.path = path
        self.vault = vault
        // A window `Snapshot` set up reads and changes nothing that's stored, as with the workspace.
        readsStore = vault.keepsWorkspace
        let stored = readsStore ? vault.root.flatMap { FoldStore.folds(for: path(), in: $0) } : nil
        lines = stored?.lines ?? []
        lineCount = stored?.lineCount ?? 0
    }

    /// The folded headings and list items, and the folded callouts or nil to go by their signs, moved along with
    /// the changes to `text` since they were folded, as in reading view, the source editor or a reload from disk.
    func folded(in text: NSString) -> (lines: [Int], callouts: [Int]?) {
        guard !lines.isEmpty || calloutLines != nil else { return ([], nil) }
        // A copy, since the editor passes its text storage's string, which goes on changing.
        let text = text as String
        guard let foldedText else {
            guard NoteLines.count(in: text as NSString) == lineCount else { return ([], nil) }
            foldedText = text
            return (lines, calloutLines)
        }
        if text == foldedText {
            return (lines, calloutLines)
        }
        if let moved, moved.text == text {
            return (moved.lines, moved.callouts)
        }
        let lines = NoteLines.map(lines, from: foldedText, to: text)
        let callouts = calloutLines.map { NoteLines.map($0, from: foldedText, to: text) }
        moved = (text, lines, callouts)
        return (lines, callouts)
    }

    func update(lines: [Int], callouts: [Int]?, in text: NSString) {
        foldedText = text as String
        moved = nil
        let count = NoteLines.count(in: text)
        guard lines != self.lines || callouts != calloutLines || count != lineCount else { return }
        let storesLines = lines != self.lines || (count != lineCount && !lines.isEmpty)
        self.lines = lines
        calloutLines = callouts
        lineCount = count
        guard storesLines, readsStore, let root = vault?.root else { return }
        // Under the note's current path, which a rename or move changes.
        FoldStore.store(lines, lineCount: count, for: path(), in: root)
    }

    /// Keeps the folds moved into `text`, which the note changed to outside the visual editor, for the next launch.
    /// The visual editor moves them with its own edits.
    func keep(_ text: String) {
        guard !lines.isEmpty || calloutLines != nil else { return }
        let moved = folded(in: text as NSString)
        update(lines: moved.lines, callouts: moved.callouts, in: text as NSString)
    }

    // MARK: Reading view

    /// The lines of `text` that start a fold, with the kind of each, kept for the next time reading view asks about
    /// the same text.
    func foldableLines(in text: String, kinds: FoldRanges.Kinds) -> [Int: FoldRanges.Fold.Kind] {
        if let cachedFoldable, cachedFoldable.kinds == kinds, cachedFoldable.text == text {
            return cachedFoldable.lines
        }
        let folds = FoldRanges(text, kinds: kinds).folds
        var foldable: [Int: FoldRanges.Fold.Kind] = [:]
        // A list item and a callout can start on the same line, and then the item, which comes first, folds.
        for (fold, line) in zip(folds, NoteLines.lines(at: folds.map(\.header.location), in: text as NSString)) where foldable[line] == nil {
            foldable[line] = fold.kind
        }
        cachedFoldable = (text, kinds, foldable)
        return foldable
    }

    /// The lines folded in `text` among the ones that can fold, by the kind of fold on each.
    func foldedLines(in text: String, foldable: [Int: FoldRanges.Fold.Kind]) -> Set<Int> {
        let saved = folded(in: text as NSString)
        let callouts = saved.callouts ?? foldable.filter { $0.value == .callout(startsFolded: true) }.map(\.key)
        return Set(saved.lines + callouts).filter { foldable[$0] != nil }
    }

    /// Folds `folded`, out of the lines that can fold in `text`, and unfolds the rest.
    func setFoldedLines(_ folded: Set<Int>, foldable: [Int: FoldRanges.Fold.Kind], in text: String) {
        let sorted = folded.sorted()
        update(
            lines: sorted.filter { foldable[$0]?.isCallout == false },
            callouts: sorted.filter { foldable[$0]?.isCallout == true },
            in: text as NSString
        )
    }
}

extension VaultModel {
    /// What folds, from the vault's Fold heading and Fold indent settings.
    var foldKinds: FoldRanges.Kinds {
        FoldRanges.Kinds(foldHeading: config.foldHeading, foldIndent: config.foldIndent)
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
