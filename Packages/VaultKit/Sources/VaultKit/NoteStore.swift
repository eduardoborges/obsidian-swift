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
        let data = try coordinatedRead(url)
        guard let text = String(data: data, encoding: .utf8) else {
            throw NoteStoreError.notUTF8
        }
        return NoteSnapshot(text: text, data: data)
    }

    /// Writes only if the file on disk still matches what was loaded, so changes from
    /// Obsidian or iCloud sync are never overwritten.
    public static func save(_ text: String, to url: URL, replacing snapshot: NoteSnapshot) throws -> NoteSnapshot {
        let newData = Data(text.utf8)
        var coordinationError: NSError?
        var result: Result<NoteSnapshot, Error> = .failure(NoteStoreError.changedOnDisk)

        NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &coordinationError) { url in
            result = Result {
                let current = try? Data(contentsOf: url)
                guard current == snapshot.data else {
                    throw NoteStoreError.changedOnDisk
                }
                try newData.write(to: url, options: .atomic)
                return NoteSnapshot(text: text, data: newData)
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
