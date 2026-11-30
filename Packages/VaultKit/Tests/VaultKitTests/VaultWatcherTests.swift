import Foundation
import Testing
@testable import VaultKit

@MainActor
@Suite struct VaultWatcherTests {
    @Test func reportsChangesButNotHiddenFiles() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "VaultWatcherTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder.appending(path: ".obsidian"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        var changes = 0
        let watcher = VaultWatcher(root: folder, latency: 0.05) { changes += 1 }
        defer { watcher.stop() }

        try Data("{}".utf8).write(to: folder.appending(path: ".obsidian/workspace.json"))
        try await Task.sleep(for: .seconds(1))
        #expect(changes == 0)

        try Data("# Nova".utf8).write(to: folder.appending(path: "Nova.md"))
        #expect(await eventually { changes > 0 })

        changes = 0
        try FileManager.default.moveItem(at: folder.appending(path: "Nova.md"), to: folder.appending(path: "Renomeada.md"))
        #expect(await eventually { changes > 0 })
    }

    /// Waits up to five seconds for `condition`.
    private func eventually(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<250 where !condition() {
            try? await Task.sleep(for: .milliseconds(20))
        }
        return condition()
    }
}
