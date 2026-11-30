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
        #expect(try base.views == BaseFile.parse("").withDefaultView().views)
        #expect(base.filters == nil)
        #expect(base.problems.isEmpty)
    }

    /// The embed goes on a line of its own, as Obsidian's command puts it, so the editor shows the base's table and
    /// not a chip.
    @Test(arguments: [
        ("Bases: |", "Bases: \n![[Untitled.base]]\n"),
        ("|Texto que já estava", "![[Untitled.base]]\nTexto que já estava"),
        ("Antes| depois", "Antes\n![[Untitled.base]]\n depois"),
        ("Linha\n|", "Linha\n![[Untitled.base]]\n"),
        ("|", "![[Untitled.base]]\n"),
    ])
    func embedsTheNewBaseOnALineOfItsOwn(note: String, expected: String) throws {
        let caret = (note as NSString).range(of: "|").location
        let text = (note as NSString).replacingCharacters(in: NSRange(location: caret, length: 1), with: "") as NSString
        let inserted = BaseFile.embedInsertion("![[Untitled.base]]", at: caret, in: text)
        let result = text.replacingCharacters(in: NSRange(location: caret, length: 0), with: inserted)
        #expect(result == expected)
        #expect(LivePreview.analyze(result).embeds.map(\.isAlone) == [true])
    }
}
