import Foundation
import Testing
@testable import VaultKit

@Suite struct CanvasStoreTests {
    private let folder: URL

    init() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "CanvasStoreTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private func file(_ text: String) throws -> URL {
        let url = folder.appending(path: "\(UUID().uuidString).canvas")
        try Data(text.utf8).write(to: url)
        return url
    }

    private func contents(of url: URL) throws -> String {
        try String(contentsOf: url, encoding: .utf8)
    }

    @Test func savesAChangeAndReadsItBack() throws {
        let url = try file(specSample)
        let snapshot = try CanvasStore.load(url)
        #expect(snapshot.canvas.nodes.count == 5)

        var canvas = snapshot.canvas
        canvas.nodes[3].content = .text("Changed")
        let saved = try CanvasStore.save(canvas, to: url, replacing: snapshot)
        #expect(saved.canvas == canvas)
        #expect(try contents(of: url) == specSample.replacingOccurrences(
            of: #""text":"Learn more:\n\n- [Apps](/docs/apps.md)\n- [Spec](spec/1.0.md)\n- [Github](https://github.com/obsidianmd/jsoncanvas)""#,
            with: #""text":"Changed""#
        ))
        #expect(try CanvasStore.load(url).canvas.nodes[3].content == .text("Changed"))

        // The snapshot a save returns is the one the next save replaces.
        canvas.nodes[3].x = 0
        _ = try CanvasStore.save(canvas, to: url, replacing: saved)
        #expect(try CanvasStore.load(url).canvas.nodes[3].x == 0)
    }

    @Test func leavesAnUnchangedCanvasAlone() throws {
        let pretty = """
            {
              "nodes": [
                { "id": "a", "type": "text", "text": "Hi", "x": 0, "y": 0, "width": 250, "height": 60 }
              ]
            }

            """
        for text in [specSample, pretty] {
            let url = try file(text)
            let snapshot = try CanvasStore.load(url)
            let saved = try CanvasStore.save(snapshot.canvas, to: url, replacing: snapshot)
            #expect(saved == snapshot)
            #expect(try contents(of: url) == text)
        }
    }

    @Test func tellsItsOwnSaveFromAChangeMadeElsewhere() throws {
        let url = try file(#"{"nodes":[{"id":"a","type":"text","text":"Hi","x":0,"y":0,"width":250,"height":60}],"edges":[]}"#)
        let snapshot = try CanvasStore.load(url)
        var canvas = snapshot.canvas
        canvas.nodes[0].x = 40
        let saved = try CanvasStore.save(canvas, to: url, replacing: snapshot)
        let reloaded = try CanvasStore.load(url)
        #expect(reloaded == saved)

        // The same bytes aren't written again, which would touch the file for sync and Obsidian.
        let fileNumber = { try FileManager.default.attributesOfItem(atPath: url.path)[.systemFileNumber] as? Int }
        let before = try fileNumber()
        #expect(try CanvasStore.save(reloaded.canvas, to: url, replacing: saved) == saved)
        #expect(try fileNumber() == before)
    }

    @Test func neverOverwritesAChangeMadeElsewhere() throws {
        let url = try file(specSample)
        let snapshot = try CanvasStore.load(url)
        let elsewhere = specSample.replacingOccurrences(of: "JSON Canvas", with: "Renamed in Obsidian")
        try Data(elsewhere.utf8).write(to: url)

        var canvas = snapshot.canvas
        canvas.nodes[1].x += 10
        #expect(throws: NoteStoreError.changedOnDisk) {
            try CanvasStore.save(canvas, to: url, replacing: snapshot)
        }
        #expect(try contents(of: url) == elsewhere)
    }

    @Test func keepsTheAppsVersionOverAChangeMadeElsewhereWhenAsked() throws {
        let url = try file(specSample)
        let snapshot = try CanvasStore.load(url)
        try Data(specSample.replacingOccurrences(of: "JSON Canvas", with: "Renamed in Obsidian").utf8).write(to: url)

        var canvas = snapshot.canvas
        canvas.nodes[1].x += 10
        let kept = try CanvasStore.overwrite(canvas, at: url)
        #expect(kept.canvas == canvas)
        #expect(try contents(of: url) == canvas.text)
        // The next save goes over the version just written.
        canvas.nodes[1].y += 10
        _ = try CanvasStore.save(canvas, to: url, replacing: kept)
        #expect(try CanvasStore.load(url).canvas.nodes[1].y == canvas.nodes[1].y)
    }

    @Test func refusesToDropEntriesItCannotRead() throws {
        let text = #"{"nodes":[{"id":"a","type":"text","text":"","x":0,"y":0,"width":1,"height":1},{"type":"text"}]}"#
        let url = try file(text)
        let snapshot = try CanvasStore.load(url)
        #expect(try CanvasStore.save(snapshot.canvas, to: url, replacing: snapshot) == snapshot)

        var canvas = snapshot.canvas
        canvas.nodes[0].x = 50
        #expect(throws: CanvasStoreError.wouldLoseData) {
            try CanvasStore.save(canvas, to: url, replacing: snapshot)
        }
        #expect(try contents(of: url) == text)
    }

    @Test func reportsFilesThatAreNotCanvases() throws {
        #expect(throws: CanvasError.notAnObject) { try CanvasStore.load(try file("[1, 2]")) }
        #expect(throws: CanvasError.self) { try CanvasStore.load(try file("{\"nodes\":")) }

        let latin1 = folder.appending(path: "latin1.canvas")
        try Data([0x7B, 0xE9, 0x7D]).write(to: latin1)
        #expect(throws: NoteStoreError.notUTF8) { try CanvasStore.load(latin1) }

        let empty = try CanvasStore.load(try file(""))
        #expect(empty.canvas == CanvasFile())
    }
}
