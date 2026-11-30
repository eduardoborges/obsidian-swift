import Foundation
import Observation
import VaultKit

/// An open canvas and the snapshot of its file that a save has to replace.
@Observable
final class CanvasDocument {
    let item: VaultItem
    private(set) var snapshot: CanvasSnapshot?
    private(set) var loadError: String?
    /// The file's date and size at the last load. The index reports every change in the vault, and the canvas
    /// is read and parsed again only when its own file changed.
    @ObservationIgnored private var loadedStamp: FileStamp?

    private struct FileStamp: Equatable {
        let modified: Date?
        let size: Int?

        init?(_ url: URL) {
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path(percentEncoded: false)) else { return nil }
            modified = attributes[.modificationDate] as? Date
            size = (attributes[.size] as? NSNumber)?.intValue
        }
    }

    var canvas: CanvasFile? { snapshot?.canvas }

    init(item: VaultItem) {
        self.item = item
        load()
    }

    /// Reads the file again, for when it may have changed on disk. Returns whether anything changed: the
    /// same bytes leave the snapshot alone, so views that show it don't redraw.
    @discardableResult
    func load() -> Bool {
        let stamp = FileStamp(item.url)
        if stamp != nil, stamp == loadedStamp, snapshot != nil {
            return false
        }
        loadedStamp = stamp
        do {
            let loaded = try CanvasStore.load(item.url)
            let hadError = loadError != nil
            if hadError { loadError = nil }
            guard loaded != snapshot else { return hadError }
            snapshot = loaded
            return true
        } catch {
            let message = switch error {
            case let error as CanvasError: error.description
            case NoteStoreError.notUTF8: "The file isn't UTF-8 text."
            default: error.localizedDescription
            }
            guard snapshot != nil || loadError != message else { return false }
            snapshot = nil
            loadError = message
            return true
        }
    }
}
