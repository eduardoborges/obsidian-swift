import CoreServices
import Foundation

/// Calls `onChange` shortly after a file or folder in the vault is created, changed, renamed or deleted.
/// It only says that something changed: the caller scans again, which also catches renames and moved
/// folders. Hidden files don't count, since Obsidian rewrites `.obsidian/workspace.json` all the time.
///
/// In the sandbox this works for a folder the user picked, while its security-scoped access lasts.
@MainActor
public final class VaultWatcher {
    private var stream: FSEventStreamRef?
    /// With symlinks resolved, as FSEvents reports paths: `/private/var/…` rather than `/var/…`.
    private let rootPath: String
    private let onChange: @MainActor () -> Void

    public init(root: URL, latency: TimeInterval = 0.2, onChange: @escaping @MainActor () -> Void) {
        let path = root.path(percentEncoded: false)
        rootPath = realpath(path, nil).map { resolved in
            defer { free(resolved) }
            return String(cString: resolved)
        } ?? path
        self.onChange = onChange

        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let flags = kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagWatchRoot
        guard let stream = FSEventStreamCreate(nil, Self.callback, &context, [path] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), latency, FSEventStreamCreateFlags(flags)) else { return }
        FSEventStreamSetDispatchQueue(stream, .main)
        FSEventStreamStart(stream)
        self.stream = stream
    }

    isolated deinit {
        stop()
    }

    /// Call before giving up access to the folder.
    public func stop() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }

    private func handle(_ events: [(path: String, flags: Int)]) {
        let matters = events.contains { event in
            event.flags & (kFSEventStreamEventFlagRootChanged | kFSEventStreamEventFlagMustScanSubDirs) != 0
                || !isHiddenOrRoot(event.path)
        }
        if matters {
            onChange()
        }
    }

    /// The root folder itself only matters when it moves, which comes with its own flag. Changes inside it
    /// arrive as events for the files.
    private func isHiddenOrRoot(_ path: String) -> Bool {
        guard path.hasPrefix(rootPath) else { return false }
        let components = path.dropFirst(rootPath.count).split(separator: "/")
        return components.isEmpty || components.contains { $0.hasPrefix(".") }
    }

    /// Runs on the main queue, where the stream is scheduled.
    private static let callback: FSEventStreamCallback = { _, info, _, paths, flags, _ in
        guard let info else { return }
        let watcher = Unmanaged<VaultWatcher>.fromOpaque(info).takeUnretainedValue()
        let paths = unsafeBitCast(paths, to: NSArray.self) as? [String] ?? []
        let events = paths.indices.map { (paths[$0], Int(flags[$0])) }
        MainActor.assumeIsolated {
            watcher.handle(events)
        }
    }
}
