import Foundation
import Testing
@testable import VaultKit

@Suite struct ZoomLevelTests {
    /// Empty defaults for this test alone.
    private static func defaults() throws -> UserDefaults {
        // A suite named by a path keeps its plist at that path in the temporary folder, not in ~/Library/Preferences.
        let suite = FileManager.default.temporaryDirectory.appending(path: "ZoomLevelTests-\(UUID().uuidString).plist")
        return try #require(UserDefaults(suiteName: suite.path(percentEncoded: false)))
    }

    @Test func scalesByOnePointTwoForEachWholeLevel() {
        #expect(ZoomLevel.scale(ZoomLevel.standard) == 1)
        #expect(abs(ZoomLevel.scale(1) - 1.2) < 1e-9)
        #expect(abs(ZoomLevel.scale(-1) - 1 / 1.2) < 1e-9)
        #expect(abs(ZoomLevel.scale(0.5) * ZoomLevel.scale(0.5) - 1.2) < 1e-9)
    }

    @Test func staysBetweenMinusTwoAndAHalfAndThree() {
        #expect(ZoomLevel.clamped(3.5) == 3)
        #expect(ZoomLevel.clamped(-3) == -2.5)
        #expect(ZoomLevel.clamped(1.5) == 1.5)
        #expect(ZoomLevel.scale(10) == ZoomLevel.scale(3))
    }

    @Test func isStandardWithNothingStored() throws {
        let vault = try TemporaryVault(["Note.md": ""])
        #expect(ZoomLevelStore(vault: vault.root, defaults: try Self.defaults()).load() == 0)
    }

    @Test func keepsEachVaultsOwnLevel() throws {
        let defaults = try Self.defaults()
        let first = try TemporaryVault(["Note.md": ""])
        let second = try TemporaryVault(["Note.md": ""])
        ZoomLevelStore(vault: first.root, defaults: defaults).save(1.5)
        #expect(ZoomLevelStore(vault: first.root, defaults: defaults).load() == 1.5)
        #expect(ZoomLevelStore(vault: second.root, defaults: defaults).load() == 0)
    }

    @Test func clampsWhatItStores() throws {
        let defaults = try Self.defaults()
        let vault = try TemporaryVault(["Note.md": ""])
        let store = ZoomLevelStore(vault: vault.root, defaults: defaults)
        store.save(4)
        #expect(store.load() == 3)
        store.save(-9)
        #expect(store.load() == -2.5)
    }
}
