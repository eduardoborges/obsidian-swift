import Foundation
import Testing
@testable import VaultKit

@Suite struct FontSizeTests {
    /// A vault whose `.obsidian/appearance.json` holds `appearance`, or that has none, and empty defaults of its own.
    private struct Setup {
        let vault: TemporaryVault
        let defaults: UserDefaults

        init(appearance: String? = nil) throws {
            vault = try TemporaryVault(appearance.map { [".obsidian/appearance.json": $0] } ?? ["Note.md": ""])
            // A suite named by a path keeps its plist at that path in the temporary folder, not in ~/Library/Preferences.
            let suite = FileManager.default.temporaryDirectory.appending(path: "FontSizeTests-\(UUID().uuidString).plist")
            defaults = try #require(UserDefaults(suiteName: suite.path(percentEncoded: false)))
        }

        var store: FontSizeStore {
            FontSizeStore(vault: vault.root, defaults: defaults)
        }
    }

    @Test func isSixteenWithNothingStoredOrWritten() throws {
        let setup = try Setup()
        #expect(setup.store.load() == 16)
        #expect(try Setup(appearance: #"{"theme": "obsidian"}"#).store.load() == 16)
    }

    @Test func startsFromTheVaultsAppearanceFileAndKeepsIt() throws {
        let setup = try Setup(appearance: #"{"baseFontSize": 18, "theme": "moonstone"}"#)
        #expect(setup.store.load() == 18)
        // Obsidian copies it to the device once. After that the file no longer counts.
        try setup.vault.write(#"{"baseFontSize": 22}"#, to: ".obsidian/appearance.json")
        #expect(setup.store.load() == 18)
    }

    @Test func aStoredSizeWinsOverTheFile() throws {
        let setup = try Setup(appearance: #"{"baseFontSize": 18}"#)
        setup.store.save(20)
        #expect(setup.store.load() == 20)
        #expect(try setup.vault.text(".obsidian/appearance.json") == #"{"baseFontSize": 18}"#)
    }

    @Test func eachVaultHasItsOwn() throws {
        let first = try Setup()
        let second = try TemporaryVault(["Note.md": ""])
        first.store.save(12)
        #expect(FontSizeStore(vault: second.root, defaults: first.defaults).load() == 16)
        #expect(first.store.load() == 12)
    }

    @Test func staysBetweenTenAndThirty() throws {
        #expect(try Setup(appearance: #"{"baseFontSize": 4}"#).store.load() == 10)
        #expect(try Setup(appearance: #"{"baseFontSize": 72}"#).store.load() == 30)
        let setup = try Setup()
        setup.store.save(31)
        #expect(setup.store.load() == 30)
        setup.store.save(9)
        #expect(setup.store.load() == 10)
        #expect(FontSize.clamped(17.5) == 17.5)
    }

    @Test func ignoresAWrittenSizeThatIsntANumber() throws {
        #expect(try Setup(appearance: #"{"baseFontSize": "18"}"#).store.load() == 16)
        // `true` would otherwise read as 1, clamped to 10.
        #expect(try Setup(appearance: #"{"baseFontSize": true}"#).store.load() == 16)
        #expect(try Setup(appearance: #"{"baseFontSize": null}"#).store.load() == 16)
        #expect(try Setup(appearance: "not json").store.load() == 16)
    }

    @Test func readsAFractionalSize() throws {
        #expect(try Setup(appearance: #"{"baseFontSize": 15.5}"#).store.load() == 15.5)
    }
}
