import Foundation

/// A canvas and the exact bytes it came from, used to spot changes made elsewhere.
public struct CanvasSnapshot: Sendable, Equatable {
    public let canvas: CanvasFile
    let file: NoteSnapshot

    /// Two snapshots are equal when they hold the same bytes. The snapshot a save returns then equals a
    /// later load of the file, though its canvas still remembers the JSON from before the edit.
    public static func == (lhs: CanvasSnapshot, rhs: CanvasSnapshot) -> Bool {
        lhs.file == rhs.file
    }
}

public enum CanvasStoreError: Error, Equatable {
    /// The file holds entries the app couldn't read, and writing the canvas would drop them.
    case wouldLoseData
}

/// Loads and saves `.canvas` files with the same checks as `NoteStore`.
public enum CanvasStore {
    /// Throws `NoteStoreError.notUTF8`, a `CanvasError` for a file that isn't a canvas, or a file system error.
    public static func load(_ url: URL) throws -> CanvasSnapshot {
        let file = try NoteStore.load(url)
        return CanvasSnapshot(canvas: try CanvasFile(parsing: file.text), file: file)
    }

    /// Writes only if the file on disk still matches `snapshot`, so changes from Obsidian or sync are never
    /// overwritten (`NoteStoreError.changedOnDisk`). A canvas equal to the snapshot's isn't written at all,
    /// which leaves a file formatted by another app as it was, and neither is one that comes out as the
    /// same bytes.
    public static func save(_ canvas: CanvasFile, to url: URL, replacing snapshot: CanvasSnapshot) throws -> CanvasSnapshot {
        guard canvas != snapshot.canvas else { return snapshot }
        guard canvas.canBeSaved else { throw CanvasStoreError.wouldLoseData }
        let text = canvas.text
        guard Data(text.utf8) != snapshot.file.data else { return CanvasSnapshot(canvas: canvas, file: snapshot.file) }
        let file = try NoteStore.save(text, to: url, replacing: snapshot.file)
        return CanvasSnapshot(canvas: canvas, file: file)
    }

    /// Writes the canvas over whatever the file holds now. Only for when someone chose to keep the app's
    /// version over one changed on disk.
    public static func overwrite(_ canvas: CanvasFile, at url: URL) throws -> CanvasSnapshot {
        guard canvas.canBeSaved else { throw CanvasStoreError.wouldLoseData }
        let file = try NoteStore.overwrite(canvas.text, at: url)
        return CanvasSnapshot(canvas: canvas, file: file)
    }
}
