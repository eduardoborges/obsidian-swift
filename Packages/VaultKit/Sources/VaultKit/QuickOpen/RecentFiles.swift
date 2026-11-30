/// The files opened last in a vault, newest first, which the quick switcher lists before the others.
public struct RecentFiles: Equatable, Sendable {
    public static let limit = 10

    /// Paths relative to the vault. Some files may have been deleted or renamed since, so the switcher shows
    /// only the ones it finds.
    public private(set) var paths: [String]

    public init(paths: [String] = []) {
        self.paths = Array(paths.prefix(Self.limit))
    }

    /// Keeps a file on the list under the path a rename or move gave it.
    public mutating func follow(_ move: FileMove) {
        paths = paths.map { move.movedPath($0) ?? $0 }
    }

    /// Puts `path` first, and drops the oldest past `limit`.
    public mutating func add(_ path: String) {
        paths.removeAll { $0 == path }
        paths.insert(path, at: 0)
        paths = Array(paths.prefix(Self.limit))
    }
}
