import Foundation

/// What the app knows about every file in a vault: its base record and, for notes, their links, tags,
/// headings, block ids, aliases and text. For canvases it keeps their text cards and the files their cards
/// show. A file is read again only when its modification date or size changes, so keeping the index current
/// costs a `stat` per file.
///
/// Each method runs to the end without suspending, so a caller never sees an index halfway through an update.
public actor VaultIndex {
    public struct Entry: Sendable {
        public let record: BaseRecord
        /// `nil` for files that aren't notes, and for notes that aren't UTF-8 text.
        public let metadata: NoteMetadata?
        /// The note's text, for search. Empty for other files.
        public let text: String
        /// Where the note's links sit, for backlinks. `nil` when `metadata` is.
        let scan: NoteScan?
        /// A canvas's text cards and the files its cards show, for search and backlinks. `nil` for other files.
        let canvas: CanvasContents?
        fileprivate let stamp: FileStamp
        /// The note couldn't be read, as when an iCloud file isn't downloaded yet. The download keeps its date
        /// and size, so the entry is read again on every pass until a read works.
        fileprivate let readFailed: Bool

        public var item: VaultItem { record.item }
    }

    private var entries: [String: Entry] = [:]
    /// Paths that changed since `update` last returned, including the ones `records(for:)` read again.
    private var unreported: Set<String> = []
    /// How many notes the index has read from disk. Tests use it to check that unchanged files stay unread.
    public private(set) var readCount = 0

    public init() {}

    /// Brings the index in line with `files`, every file the vault has: reads the notes that are new or
    /// changed, and drops the files that are gone. Returns the paths whose entries changed since the last
    /// update, so a change that `records(for:)` picked up first is still reported once.
    @discardableResult
    public func update(files: [VaultItem]) -> Set<String> {
        refresh(files)
        let paths = Set(files.map(\.path))
        for path in entries.keys where !paths.contains(path) {
            entries[path] = nil
            unreported.insert(path)
        }
        defer { unreported = [] }
        return unreported
    }

    /// The base records for `files`, in their order, with any file that changed on disk read again first.
    public func records(for files: [VaultItem]) -> [BaseRecord] {
        refresh(files)
        return files.compactMap { entries[$0.path]?.record }
    }

    public func entry(atPath path: String) -> Entry? {
        entries[path]
    }

    public var allEntries: [String: Entry] {
        entries
    }

    /// The aliases of every note that has some, by path.
    public var aliases: [String: [String]] {
        entries.compactMapValues { entry in
            guard let aliases = entry.metadata?.aliases, !aliases.isEmpty else { return nil }
            return aliases
        }
    }

    private func refresh(_ files: [VaultItem]) {
        var stale: [(file: VaultItem, stamp: FileStamp)] = []
        for file in files {
            guard let stamp = FileStamp(of: file.url) else {
                // Gone since the tree was scanned.
                if entries.removeValue(forKey: file.path) != nil {
                    unreported.insert(file.path)
                }
                continue
            }
            if let entry = entries[file.path], entry.stamp == stamp, !entry.readFailed {
                continue
            }
            stale.append((file, stamp))
        }

        // Reading and parsing a few hundred notes one after another takes most of a second when the index is
        // first built, so the work is spread over every core.
        let built = stale.concurrentMap { Self.entry(for: $0.file, stamp: $0.stamp) }
        for entry in built {
            let previous = entries.updateValue(entry, forKey: entry.item.path)
            let failedAgain = previous.map { $0.readFailed && entry.readFailed && $0.stamp == entry.stamp } ?? false
            if !failedAgain {
                unreported.insert(entry.item.path)
            }
        }
        readCount += stale.count { $0.file.kind == .note }
    }

    /// Reads after the `stat`. If the file changes in between, its next `stat` won't match and it is read again.
    private static func entry(for file: VaultItem, stamp: FileStamp) -> Entry {
        var text: String?
        var readFailed = false
        if file.kind == .note || file.kind == .canvas {
            do {
                text = try NoteStore.loadUncoordinated(file.url).text
            } catch NoteStoreError.notUTF8 {
                // The same bytes would fail the same way.
            } catch {
                readFailed = true
            }
        }
        let noteText = file.kind == .note ? text : nil
        let (record, bodyScan, metadata) = BaseRecord.read(file, text: noteText, size: stamp.size, created: stamp.created, modified: stamp.modified)
        var scan: NoteScan?
        if let bodyScan, let metadata {
            scan = NoteScan(bodyScan, propertyLinks: metadata.links.filter(\.isProperty))
        }
        var canvas: CanvasContents?
        if file.kind == .canvas {
            canvas = text.map { CanvasContents(text: $0, of: file) } ?? .empty
        }
        return Entry(
            record: record,
            metadata: metadata,
            text: noteText ?? "",
            scan: scan,
            canvas: canvas,
            stamp: stamp,
            readFailed: readFailed
        )
    }
}

extension Array where Element: Sendable {
    func concurrentMap<T: Sendable>(_ transform: @Sendable (Element) -> T) -> [T] {
        [T](unsafeUninitializedCapacity: count) { buffer, initializedCount in
            // Each iteration writes only its own slot.
            nonisolated(unsafe) let slots = buffer
            DispatchQueue.concurrentPerform(iterations: count) { index in
                (slots.baseAddress! + index).initialize(to: transform(self[index]))
            }
            initializedCount = count
        }
    }
}

/// A file's size and dates, straight from `stat`. `URL.resourceValues` would cache them on the URL, and the
/// index asks the same URLs again and again.
struct FileStamp: Equatable, Sendable {
    let size: Int
    let modified: Date
    let created: Date

    init?(of url: URL) {
        var info = stat()
        guard stat(url.path(percentEncoded: false), &info) == 0 else { return nil }
        size = Int(info.st_size)
        modified = Self.date(info.st_mtimespec)
        created = Self.date(info.st_birthtimespec)
    }

    /// The same arithmetic Foundation uses, so the dates equal the ones `resourceValues` gives.
    private static func date(_ time: timespec) -> Date {
        Date(timeIntervalSinceReferenceDate: TimeInterval(time.tv_sec) - Date.timeIntervalBetween1970AndReferenceDate + 1.0e-9 * TimeInterval(time.tv_nsec))
    }
}
