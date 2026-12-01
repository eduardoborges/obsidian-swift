import Foundation

/// Obsidian's window zoom, which View › Zoom In (⌘=), Zoom Out (⌘-) and Actual Size (⌘0) change without touching
/// Appearance › Font size. Each step is half a level, from -2.5 to 3, and each whole level scales by 1.2, as Obsidian's
/// Zoom level setting shows it.
public enum ZoomLevel {
    public static let range: ClosedRange<Double> = -2.5...3
    public static let step = 0.5
    public static let standard = 0.0

    public static func clamped(_ level: Double) -> Double {
        min(max(level, range.lowerBound), range.upperBound)
    }

    /// How many times bigger things show at `level` than at the standard level.
    public static func scale(_ level: Double) -> Double {
        pow(1.2, clamped(level))
    }
}

/// Each vault's zoom level on this Mac, kept in the user defaults under the vault folder's path, as Obsidian keeps it
/// with each vault's window.
public struct ZoomLevelStore {
    private let vault: URL
    private let defaults: UserDefaults

    private static let key = "zoomLevel"

    public init(vault: URL, defaults: UserDefaults = .standard) {
        self.vault = vault
        self.defaults = defaults
    }

    public func load() -> Double {
        let stored = (defaults.dictionary(forKey: Self.key)?[vault.path(percentEncoded: false)] as? NSNumber)?.doubleValue
        return stored.map(ZoomLevel.clamped) ?? ZoomLevel.standard
    }

    public func save(_ level: Double) {
        var byVault = defaults.dictionary(forKey: Self.key) ?? [:]
        byVault[vault.path(percentEncoded: false)] = ZoomLevel.clamped(level)
        defaults.set(byVault, forKey: Self.key)
    }
}
