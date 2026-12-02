import Foundation

/// Obsidian's Appearance › Font size: the size of the text in the editing and reading views, in points.
///
/// Obsidian 1.15 keeps it on each device, not in the vault, so it doesn't sync. While the device has no size of its
/// own, it reads `baseFontSize` from the vault's `.obsidian/appearance.json`, where older versions wrote it, and keeps
/// that size from then on. It never writes the file.
public enum FontSize {
    /// The slider's range, which a stored or written size is clamped to.
    public static let range: ClosedRange<Double> = 10...30
    /// How far the slider moves it, and how far Increase and Decrease font size do.
    public static let step: Double = 1
    public static let standard: Double = 16

    public static func clamped(_ size: Double) -> Double {
        min(max(size, range.lowerBound), range.upperBound)
    }

    /// `baseFontSize` from the vault's `appearance.json`, or nil when it has none or it isn't a number.
    public static func written(inVault root: URL) -> Double? {
        let json = VaultConfig.jsonObject(at: VaultConfig.folder(inVault: root).appending(path: "appearance.json"))
        // JSON's `true` reads as an NSNumber too.
        guard let number = json["baseFontSize"] as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        return number.doubleValue.isFinite ? number.doubleValue : nil
    }
}

/// Each vault's font size on this Mac. It lives in the user defaults under the vault folder's path, the way Obsidian
/// keeps it in the device's local storage for each vault.
public struct FontSizeStore {
    private let vault: URL
    private let defaults: UserDefaults

    private static let key = "fontSize"

    public init(vault: URL, defaults: UserDefaults = .standard) {
        self.vault = vault
        self.defaults = defaults
    }

    /// The size stored for the vault. Without one, the size in the vault's `appearance.json`, which is stored from
    /// then on, or else the default.
    public func load() -> Double {
        if let stored = stored {
            return FontSize.clamped(stored)
        }
        guard let written = FontSize.written(inVault: vault) else { return FontSize.standard }
        save(written)
        return FontSize.clamped(written)
    }

    public func save(_ size: Double) {
        var byVault = defaults.dictionary(forKey: Self.key) ?? [:]
        byVault[vault.path(percentEncoded: false)] = FontSize.clamped(size)
        defaults.set(byVault, forKey: Self.key)
    }

    private var stored: Double? {
        (defaults.dictionary(forKey: Self.key)?[vault.path(percentEncoded: false)] as? NSNumber)?.doubleValue
    }
}
