import Foundation
import Observation
import VaultKit

/// What the properties panel needs to know about the vault: whether `app.json` shows properties in the note,
/// the types `types.json` declares, and the properties the other notes use.
@Observable
final class PropertySettings {
    private(set) var display = AppSettings.PropertiesInDocument.visible
    private(set) var declaredTypes: [String: PropertyType] = [:]
    private(set) var catalog = PropertyCatalog()
    /// Why the last type change didn't reach `types.json`.
    var error: String?
    private var root: URL?

    /// Reads nothing yet: a view builds this every time its parent redraws, and keeps only the first one.
    init(root: URL?) {
        self.root = root
    }

    /// Reads the settings files again, and the properties of every note from the index. The files are small,
    /// and Obsidian may have changed them since.
    func reload(from vault: VaultModel) async {
        root = vault.root
        readFiles()
        let catalog = await vault.index.propertyCatalog()
        // Each assignment redraws the panel, and most index changes leave the catalog as it was.
        if catalog != self.catalog { self.catalog = catalog }
    }

    /// Call before the note shows, so a vault that hides its properties never flashes them.
    func readFiles() {
        guard let root else { return }
        let display = AppSettings(vault: root).propertiesInDocument
        let declaredTypes = PropertyType.declared(inVault: root)
        if display != self.display { self.display = display }
        if declaredTypes != self.declaredTypes { self.declaredTypes = declaredTypes }
    }

    func type(of property: FrontmatterProperty) -> PropertyType {
        type(forKey: property.key, value: property.value)
    }

    func type(forKey key: String, value: BaseValue = .null) -> PropertyType {
        .resolved(forKey: key, declared: declaredTypes, catalog: catalog, value: value)
    }

    /// Saves the type in `types.json`, which every note and base reads it from.
    func setType(_ type: PropertyType, forKey key: String) {
        guard let root else { return }
        do {
            try PropertyType.declare(type, forKey: key, inVault: root)
            declaredTypes[key] = type
            error = nil
        } catch {
            self.error = "Couldn't save the type of “\(key)” in .obsidian/types.json: \(error.localizedDescription)"
        }
    }

    /// Names for a new property, from `types.json` and the other notes, that start with or hold `draft`. A
    /// property the note has already isn't offered.
    func suggestedNames(for draft: String, excluding existing: Set<String>) -> [String] {
        let query = draft.trimmingCharacters(in: .whitespaces)
        let names = catalog.names + declaredTypes.keys.sorted().filter { !catalog.names.contains($0) }
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        let candidates = names.filter { !existing.contains($0) && $0 != query }
        guard !query.isEmpty else { return Array(candidates.prefix(8)) }
        let prefixed = candidates.filter { $0.range(of: query, options: options.union(.anchored)) != nil }
        let containing = candidates.filter { !prefixed.contains($0) && $0.range(of: query, options: options) != nil }
        return Array((prefixed + containing).prefix(8))
    }
}
