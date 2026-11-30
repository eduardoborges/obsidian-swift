import Foundation

/// The notes whose links a move broke, and the canvases whose cards point into it, each read and rewritten,
/// ready to save.
///
/// It's planned once the move happened on disk, and can wait for the user to say whether to update the links.
/// Saving then writes each file only if it still holds what the plan read, and lists the ones that changed in
/// the meantime, so an edit made elsewhere is never overwritten.
public struct LinkUpdate: Sendable {
    public struct Change: Sendable {
        /// Where the file was before the move.
        public let oldPath: String
        /// The file, where it is now.
        public let file: VaultItem
        /// What the file held when the update was planned.
        let snapshot: NoteSnapshot
        public let text: String
        public let linkCount: Int
    }

    /// What saving did with each change, by vault path.
    public struct Outcome: Equatable, Sendable {
        public var saved: [String] = []
        /// Changed on disk since the update was planned, so left as they were.
        public var changedOnDisk: [String] = []
        /// Couldn't be written, as when a file went away.
        public var failed: [String] = []
    }

    public let rewriter: LinkRewriter
    /// In vault path order.
    public let changes: [Change]

    public var linkCount: Int {
        changes.reduce(0) { $0 + $1.linkCount }
    }

    /// Plans the update for `rewriter.move`, which already happened on disk.
    /// - Parameters:
    ///   - entries: The vault index from before the move, keyed by the old paths. Its links pick the notes to
    ///     read, and each one is read again from disk for the rewrite.
    ///   - after: Every file in the vault now.
    ///   - skipping: Paths, after the move, of notes the caller rewrites itself, like the note open in the editor.
    public init(rewriter: LinkRewriter, entries: [String: VaultIndex.Entry], after: [VaultItem], skipping: Set<String> = []) {
        self.rewriter = rewriter
        let files = Dictionary(after.allFiles.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
        let move = rewriter.move

        var changes: [Change] = []
        for (oldPath, entry) in entries where entry.item.kind == .note {
            guard let scan = entry.scan, scan.links.contains(where: { rewriter.breaks($0.link, inNoteAt: oldPath) }) else { continue }
            let path = move.movedPath(oldPath) ?? oldPath
            guard !skipping.contains(path), let file = files[path],
                  let snapshot = try? NoteStore.load(file.url),
                  let rewrite = rewriter.rewrite(snapshot.text, notePath: oldPath) else { continue }
            changes.append(Change(oldPath: oldPath, file: file, snapshot: snapshot, text: rewrite.text, linkCount: rewrite.linkCount))
        }
        // A vault holds few canvases, and the index keeps no links for them, so each one is read.
        for file in files.values where file.kind == .canvas && !skipping.contains(file.path) {
            guard let snapshot = try? NoteStore.load(file.url), let rewrite = rewriter.rewriteCanvas(snapshot.text) else { continue }
            let oldPath = move.reversed.movedPath(file.path) ?? file.path
            changes.append(Change(oldPath: oldPath, file: file, snapshot: snapshot, text: rewrite.text, linkCount: rewrite.linkCount))
        }
        self.changes = changes.sorted { $0.file.path < $1.file.path }
    }

    /// Writes every change whose file still holds what the plan read, but for the files at `skipping`, which the
    /// caller changes another way, as through an editor showing one.
    public func save(skipping: Set<String> = []) -> Outcome {
        var outcome = Outcome()
        for change in changes where !skipping.contains(change.file.path) {
            do {
                _ = try NoteStore.save(change.text, to: change.file.url, replacing: change.snapshot)
                outcome.saved.append(change.file.path)
            } catch NoteStoreError.changedOnDisk {
                outcome.changedOnDisk.append(change.file.path)
            } catch {
                outcome.failed.append(change.file.path)
            }
        }
        return outcome
    }
}

extension VaultIndex {
    /// Every entry, with the files that changed on disk read again first. The changes are still reported by the
    /// next `update`.
    public func currentEntries(for files: [VaultItem]) -> [String: Entry] {
        _ = records(for: files)
        return allEntries
    }
}
