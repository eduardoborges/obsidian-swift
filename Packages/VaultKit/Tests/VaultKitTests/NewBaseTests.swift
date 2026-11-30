import Foundation
import Testing
@testable import VaultKit

@Suite struct NewBaseTests {
    @Test func createsAnUntitledBaseWithATableView() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "NewBaseTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let first = try BaseFile.createUntitled(in: folder)
        let second = try BaseFile.createUntitled(in: folder)
        #expect(first.lastPathComponent == "Untitled.base")
        #expect(second.lastPathComponent == "Untitled 1.base")

        let base = try BaseFile.parse(try String(contentsOf: first, encoding: .utf8))
        #expect(base.views.map(\.name) == ["Table"])
        #expect(base.views.map(\.type) == ["table"])
        #expect(base.filters == nil)
        #expect(base.problems.isEmpty)
    }
}
