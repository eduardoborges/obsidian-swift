import Foundation

/// A note's text and the exact bytes it came from, used to spot changes made elsewhere.
public struct NoteSnapshot: Sendable, Equatable {
    public let text: String
    let data: Data
}

public enum NoteStoreError: Error, Equatable {
    case notUTF8
    case changedOnDisk
}

public enum NoteStore {
    public static func load(_ url: URL) throws -> NoteSnapshot {
        try snapshot(of: coordinatedRead(url))
    }

    /// Reads like `load` but skips the file coordinator. Meant for passes over every note, like building the
    /// index, where a coordinated read costs about 0.7 ms and the read itself a few microseconds. Edits go
    /// through `load` and `save`, which coordinate.
    public static func loadUncoordinated(_ url: URL) throws -> NoteSnapshot {
        try snapshot(of: Data(contentsOf: url))
    }

    private static func snapshot(of data: Data) throws -> NoteSnapshot {
        guard let text = String(data: data, encoding: .utf8) else {
            throw NoteStoreError.notUTF8
        }
        return NoteSnapshot(text: text, data: data)
    }

    /// Writes only if the file on disk still matches what was loaded, so changes from
    /// Obsidian or iCloud sync are never overwritten.
    public static func save(_ text: String, to url: URL, replacing snapshot: NoteSnapshot) throws -> NoteSnapshot {
        try save(NoteSnapshot(text: text, data: Data(text.utf8)), to: url, replacing: snapshot)
    }

    /// Writes the exact bytes of `snapshot` back, on the same condition. Undo uses it, since the text alone
    /// can lose bytes the file had, like a byte order mark.
    public static func save(_ snapshot: NoteSnapshot, to url: URL, replacing current: NoteSnapshot) throws -> NoteSnapshot {
        var coordinationError: NSError?
        var result: Result<NoteSnapshot, Error> = .failure(NoteStoreError.changedOnDisk)

        NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &coordinationError) { url in
            result = Result {
                let onDisk = try? Data(contentsOf: url)
                guard onDisk == current.data else {
                    throw NoteStoreError.changedOnDisk
                }
                try snapshot.data.write(to: url, options: .atomic)
                return snapshot
            }
        }

        if let coordinationError { throw coordinationError }
        return try result.get()
    }

    private static func coordinatedRead(_ url: URL) throws -> Data {
        var coordinationError: NSError?
        var result: Result<Data, Error> = .success(Data())

        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { url in
            result = Result { try Data(contentsOf: url) }
        }

        if let coordinationError { throw coordinationError }
        return try result.get()
    }
}

extension NoteStore {
    /// Writes without checking what is on disk. Only for when the user chose to keep their version.
    public static func overwrite(_ text: String, at url: URL) throws -> NoteSnapshot {
        let data = Data(text.utf8)
        var coordinationError: NSError?
        var writeError: Error?

        NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &coordinationError) { url in
            do { try data.write(to: url, options: .atomic) } catch { writeError = error }
        }

        if let error = coordinationError ?? writeError { throw error }
        return NoteSnapshot(text: text, data: data)
    }
}
