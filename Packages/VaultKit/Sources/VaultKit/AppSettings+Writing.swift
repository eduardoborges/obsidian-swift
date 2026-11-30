import Foundation

extension AppSettings {
    /// Changes the settings in the `app.json` of the vault at `root`, the way Obsidian's Settings window does.
    ///
    /// Reads the file again, applies `change` to what it holds, and writes only the keys whose values changed.
    /// Keys this app doesn't know, and anything Obsidian changed in the meantime, stay as they were. Setting
    /// `alwaysUpdateLinks` to nil takes its key out. Creates the file and its folder when a change needs them, and
    /// writes through a symlinked `app.json` to the file it points to. Returns the settings as written.
    @discardableResult
    public static func update(inVault root: URL, _ change: (inout AppSettings) -> Void) throws -> AppSettings {
        // An atomic write replaces the file, so writing to a symlink would turn it into a copy.
        let url = file(inVault: root).resolvingSymlinksInPath()

        var coordinationError: NSError?
        var result: Result<AppSettings, Error> = .success(AppSettings())
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forMerging, error: &coordinationError) { url in
            result = Result {
                let text = try Self.text(at: url)
                let current = AppSettings(json: text.map { VaultConfig.jsonObject(in: Data($0.utf8)) } ?? [:])
                var updated = current
                change(&updated)
                if let changed = try current.json(updating: text, to: updated), changed != text {
                    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try Data(changed.utf8).write(to: url, options: .atomic)
                }
                return updated
            }
        }
        if let coordinationError { throw coordinationError }
        return try result.get()
    }

    /// `text` is `app.json` as it is now, or nil when there's none, and these settings are what it holds. Returns
    /// the text with the keys that differ in `updated` changed, or `text` itself when none do.
    func json(updating text: String?, to updated: AppSettings) throws(JSONObjectTextError) -> String? {
        var object = try JSONObjectText(text ?? "{}")
        var changed = false
        for field in Self.fields {
            let value = field.value(updated)
            guard value != field.value(self) else { continue }
            changed = true
            if let value {
                try object.set(field.key, to: value)
            } else {
                try object.remove(field.key)
            }
        }
        return changed ? object.text : text
    }

    /// Nil when the file doesn't exist. Throws when it exists but can't be read as text.
    private static func text(at url: URL) throws -> String? {
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else { return nil }
        guard let text = String(data: try Data(contentsOf: url), encoding: .utf8) else {
            throw JSONObjectTextError.notAnObject
        }
        return text
    }
}
