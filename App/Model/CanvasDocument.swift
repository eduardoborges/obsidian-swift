import Foundation
import Observation
import VaultKit

/// An open canvas and the snapshot of its file that a save has to replace.
@Observable
final class CanvasDocument {
    let item: VaultItem
    private(set) var snapshot: CanvasSnapshot?
    private(set) var loadError: String?

    var canvas: CanvasFile? { snapshot?.canvas }

    init(item: VaultItem) {
        self.item = item
        load()
    }

    /// Reads the file again, for when it may have changed on disk.
    func load() {
        do {
            snapshot = try CanvasStore.load(item.url)
            loadError = nil
        } catch {
            snapshot = nil
            loadError = switch error {
            case let error as CanvasError: error.description
            case NoteStoreError.notUTF8: "The file isn't UTF-8 text."
            default: error.localizedDescription
            }
        }
    }
}
