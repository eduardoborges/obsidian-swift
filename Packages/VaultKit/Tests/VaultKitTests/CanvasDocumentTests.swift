import Foundation
import Testing
@testable import VaultKit

@MainActor
@Suite struct CanvasDocumentTests {
    let vault: URL
    let item: VaultItem

    init() throws {
        vault = try copyOfSampleVault()
        item = try #require(try VaultScanner.scan(vault).item(atPath: "Projetos/Mapa do app.canvas"))
    }

    /// What the file holds, as the text the app would write for it.
    private func disk() throws -> String {
        try CanvasStore.load(item.url).canvas.text
    }

    /// The canvas with its first node moved right by `dx`.
    private func moved(_ canvas: CanvasFile, by dx: Int) -> CanvasFile {
        var canvas = canvas
        canvas.moveNodes([canvas.nodes[0].id], x: dx, y: 0)
        return canvas
    }

    @Test func savesShortlyAfterAChange() async throws {
        let document = CanvasDocument(item: item, autosaveDelay: .milliseconds(20))
        let edited = moved(try #require(document.canvas), by: 20)
        document.update(edited)
        #expect(try disk() != edited.text)

        try await Task.sleep(for: .milliseconds(200))
        #expect(try disk() == edited.text)
        #expect(!document.isDirty)
    }

    @Test func aDragThatEndsWhereItBeganStillSavesTheChangeBeforeIt() async throws {
        let document = CanvasDocument(item: item, autosaveDelay: .milliseconds(20))
        let edited = moved(try #require(document.canvas), by: 20)
        document.update(edited)
        // The drag's steps, the last one back where it started.
        document.update(moved(edited, by: 7), saving: false)
        document.update(edited, saving: false)

        try await Task.sleep(for: .milliseconds(200))
        #expect(try disk() == edited.text)
        #expect(!document.isDirty)
    }

    @Test func aDragDoesNotSaveBeforeItEnds() async throws {
        let document = CanvasDocument(item: item, autosaveDelay: .milliseconds(20))
        let before = try disk()
        document.update(moved(try #require(document.canvas), by: 20), saving: false)

        try await Task.sleep(for: .milliseconds(200))
        #expect(try disk() == before)
        #expect(document.isDirty)
    }

    @Test func flagsAConflictInsteadOfOverwriting() throws {
        let document = CanvasDocument(item: item)
        document.update(moved(try #require(document.canvas), by: 20))
        let other = try String(contentsOf: item.url, encoding: .utf8) + "\n"
        try Data(other.utf8).write(to: item.url)

        document.saveIfNeeded()
        #expect(document.hasConflict)
        #expect(try String(contentsOf: item.url, encoding: .utf8) == other)
    }
}
