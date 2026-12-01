import Foundation
import Observation

/// What closing a canvas did with edits that couldn't go into its file.
public enum CanvasCloseOutcome: Equatable, Sendable {
    /// They went into this conflicted copy next to the canvas.
    case copied(URL)
    /// Neither the file nor a copy could take them, for this reason.
    case lost(String)
}

/// An open canvas: the file as last read or written, and the canvas as edited here, which saves itself shortly
/// after the last change. A save never overwrites a canvas that changed on disk: the document says so instead,
/// and waits for a choice between the two versions.
@MainActor
@Observable
public final class CanvasDocument {
    public let item: VaultItem
    public private(set) var snapshot: CanvasSnapshot?
    /// The canvas with the edits made here, ahead of the file until the next save.
    public private(set) var canvas: CanvasFile?
    public private(set) var loadError: String?
    /// The file changed on disk while there were edits here that it doesn't have.
    public private(set) var hasConflict = false
    public private(set) var saveError: String?
    /// Runs after each write to the file, so the vault index can catch up without waiting for the file system.
    @ObservationIgnored public var onSave: (() -> Void)?
    /// The file's date and size at the last load or save. The index reports every change in the vault, and the
    /// canvas is read and parsed again only when its own file changed.
    @ObservationIgnored private var loadedStamp: FileStamp?
    /// The save due after the pause. Tests wait on it, because when it runs depends on how busy the machine is.
    @ObservationIgnored private(set) var autosave: Task<Void, Never>?
    /// The canvas last kept in a conflicted copy, so closing twice writes one copy.
    @ObservationIgnored private var copiedCanvas: CanvasFile?
    /// How long after the last change the canvas saves, as a note does.
    @ObservationIgnored private let autosaveDelay: Duration

    private struct FileStamp: Equatable {
        let modified: Date?
        let size: Int?

        init?(_ url: URL) {
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path(percentEncoded: false)) else { return nil }
            modified = attributes[.modificationDate] as? Date
            size = (attributes[.size] as? NSNumber)?.intValue
        }
    }

    public init(item: VaultItem, autosaveDelay: Duration = .seconds(1)) {
        self.item = item
        self.autosaveDelay = autosaveDelay
        load()
    }

    public var isDirty: Bool {
        canvas != nil && canvas != snapshot?.canvas
    }

    /// Whether a save could write the canvas: one with entries the app couldn't read can't be, since writing it
    /// would drop them.
    public var canBeSaved: Bool {
        canvas?.canBeSaved ?? false
    }

    /// Reads the file again, for when it may have changed on disk. Returns whether the canvas changed: the same
    /// bytes leave it alone, so views that show it don't redraw. With edits here that aren't saved yet, a change
    /// on disk raises the conflict rather than replacing them.
    @discardableResult
    public func load() -> Bool {
        let stamp = FileStamp(item.url)
        if stamp != nil, stamp == loadedStamp, snapshot != nil {
            return false
        }
        loadedStamp = stamp
        if isDirty {
            if let disk = try? CanvasStore.load(item.url), disk != snapshot, !hasConflict {
                autosave?.cancel()
                autosave = nil
                hasConflict = true
            }
            return false
        }
        do {
            let loaded = try CanvasStore.load(item.url)
            let hadError = loadError != nil
            if hadError { loadError = nil }
            guard loaded != snapshot else { return hadError }
            snapshot = loaded
            canvas = loaded.canvas
            return true
        } catch {
            let message = switch error {
            case let error as CanvasError: error.description
            case NoteStoreError.notUTF8: "The file isn't UTF-8 text."
            default: error.localizedDescription
            }
            guard snapshot != nil || loadError != message else { return false }
            snapshot = nil
            canvas = nil
            loadError = message
            return true
        }
    }

    /// Takes the canvas as edited, and saves it after a short pause. With `saving` off, as while a drag is still
    /// moving cards, the change starts no save of its own, but a save already due waits for the pause after it.
    /// So a drag that ends where it began still saves the change made just before it.
    public func update(_ canvas: CanvasFile, saving: Bool = true) {
        self.canvas = canvas
        if saving || autosave != nil {
            scheduleSave()
        }
    }

    public func saveIfNeeded() {
        autosave?.cancel()
        autosave = nil
        guard let canvas, let snapshot, isDirty, !hasConflict else { return }
        do {
            self.snapshot = try CanvasStore.save(canvas, to: item.url, replacing: snapshot)
            loadedStamp = FileStamp(item.url)
            saveError = nil
            onSave?()
        } catch NoteStoreError.changedOnDisk {
            hasConflict = true
        } catch CanvasStoreError.wouldLoseData {
            saveError = "The canvas has entries the app can't read, and saving would drop them."
        } catch {
            saveError = error.localizedDescription
        }
    }

    /// Resolves a conflict by dropping the edits made here. Returns whether the file could be read.
    @discardableResult
    public func useVersionOnDisk() -> Bool {
        guard let fresh = try? CanvasStore.load(item.url) else { return false }
        snapshot = fresh
        canvas = fresh.canvas
        loadedStamp = FileStamp(item.url)
        hasConflict = false
        saveError = nil
        return true
    }

    /// Resolves a conflict by writing the edits made here over the file.
    public func keepMyVersion() {
        guard let canvas else { return }
        do {
            snapshot = try CanvasStore.overwrite(canvas, at: item.url)
            loadedStamp = FileStamp(item.url)
            hasConflict = false
            saveError = nil
            onSave?()
        } catch {
            saveError = error.localizedDescription
        }
    }

    /// Call before leaving the canvas, and before the app quits. Edits that can't be saved in place, after a
    /// conflict or a write error, go to a "conflicted copy" next to it. Returns `nil` when nothing was left
    /// unsaved, and says where the edits went otherwise, or why they couldn't go anywhere.
    @discardableResult
    public func close() -> CanvasCloseOutcome? {
        saveIfNeeded()
        guard isDirty, let canvas, canvas.canBeSaved, canvas != copiedCanvas else { return nil }
        do {
            let copy = try Self.writeConflictedCopy(of: item.url, text: canvas.text)
            copiedCanvas = canvas
            onSave?()
            return .copied(copy)
        } catch {
            return .lost(error.localizedDescription)
        }
    }

    private func scheduleSave() {
        autosave?.cancel()
        autosave = Task { [weak self, autosaveDelay] in
            try? await Task.sleep(for: autosaveDelay)
            guard !Task.isCancelled else { return }
            self?.saveIfNeeded()
        }
    }

    /// Writes `Name (conflicted copy).canvas` beside the canvas, numbered when that name is taken.
    private static func writeConflictedCopy(of url: URL, text: String) throws -> URL {
        let folder = url.deletingLastPathComponent()
        let name = url.deletingPathExtension().lastPathComponent
        var candidate = folder.appending(path: "\(name) (conflicted copy).canvas")
        var counter = 2
        while FileManager.default.fileExists(atPath: candidate.path(percentEncoded: false)) {
            candidate = folder.appending(path: "\(name) (conflicted copy \(counter)).canvas")
            counter += 1
        }
        try Data(text.utf8).write(to: candidate, options: .withoutOverwriting)
        return candidate
    }
}
