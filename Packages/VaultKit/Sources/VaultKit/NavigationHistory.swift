import Foundation

/// The files a window opened, to go back and forward through as in a browser. Each entry is a file and the
/// heading or block it opened at.
public struct NavigationHistory: Equatable, Sendable {
    public struct Entry: Hashable, Sendable {
        /// The file's vault path.
        public let path: String
        /// Nil for the top of the file.
        public let subpath: LinkSubpath?

        public init(path: String, subpath: LinkSubpath? = nil) {
            self.path = path
            self.subpath = subpath
        }
    }

    /// The entries behind `current`, the most recent last.
    public private(set) var back: [Entry] = []
    public private(set) var current: Entry?
    /// The entries ahead of `current`, the next one last.
    public private(set) var forward: [Entry] = []

    /// How many entries `back` keeps. The oldest go first.
    public static let limit = 100

    public init() {}

    public var canGoBack: Bool { !back.isEmpty }
    public var canGoForward: Bool { !forward.isEmpty }

    /// Records opening `entry`. Going somewhere new drops the entries ahead, and opening the current entry
    /// again records nothing.
    public mutating func visit(_ entry: Entry) {
        guard entry != current else { return }
        // Back to the entry just left, as after a folder was selected, which is nowhere new either.
        if current == nil, back.last == entry {
            current = back.removeLast()
            return
        }
        if let current {
            back.append(current)
            if back.count > Self.limit {
                back.removeFirst(back.count - Self.limit)
            }
        }
        current = entry
        forward.removeAll()
    }

    /// Records that the window stopped showing `current` without opening another file, as when a folder is
    /// selected. Back then returns to the file it showed.
    public mutating func leave() {
        guard let current else { return }
        back.append(current)
        if back.count > Self.limit {
            back.removeFirst(back.count - Self.limit)
        }
        self.current = nil
    }

    /// Points the entries at where their files went after `move`, so Back and Forward still reach a file that was
    /// renamed or moved, or was in a folder that was.
    public mutating func follow(_ move: FileMove) {
        func moved(_ entry: Entry) -> Entry {
            move.movedPath(entry.path).map { Entry(path: $0, subpath: entry.subpath) } ?? entry
        }
        back = back.map(moved)
        current = current.map(moved)
        forward = forward.map(moved)
    }

    /// Steps back to the most recent entry `isAvailable` accepts, and drops the ones it passes over, like a file
    /// deleted since. Nil, with nothing changed, when no entry is available.
    public mutating func goBack(where isAvailable: (Entry) -> Bool = { _ in true }) -> Entry? {
        guard let index = back.lastIndex(where: isAvailable) else { return nil }
        if let current { forward.append(current) }
        current = back[index]
        back.removeSubrange(index...)
        return current
    }

    /// Steps forward the same way `goBack` steps back.
    public mutating func goForward(where isAvailable: (Entry) -> Bool = { _ in true }) -> Entry? {
        guard let index = forward.lastIndex(where: isAvailable) else { return nil }
        if let current { back.append(current) }
        current = forward[index]
        forward.removeSubrange(index...)
        return current
    }
}
