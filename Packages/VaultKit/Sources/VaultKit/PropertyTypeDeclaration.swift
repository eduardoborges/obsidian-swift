import Foundation

extension PropertyType {
    /// Saves `type` for `key` in the vault's `.obsidian/types.json`, as Obsidian does when you pick a property's
    /// type. The other keys and types stay as written, unknown ones included, and the file is written the way
    /// Obsidian writes it, with `JSON.stringify(data, null, 2)`. Creates the file and its folder when there are
    /// none, and leaves a file that isn't a JSON object alone, throwing instead.
    public static func declare(_ type: PropertyType, forKey key: String, inVault root: URL) throws {
        // An atomic write replaces the file, so writing to a symlink would turn it into a copy.
        let url = VaultConfig.folder(inVault: root).appending(path: "types.json").resolvingSymlinksInPath()
        var coordinationError: NSError?
        var result: Result<Void, Error> = .success(())
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forMerging, error: &coordinationError) { url in
            result = Result {
                let existing = FileManager.default.fileExists(atPath: url.path(percentEncoded: false))
                    ? String(decoding: try Data(contentsOf: url), as: UTF8.self) : nil
                guard let text = try declaring(type, forKey: key, in: existing) else { return }
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data(text.utf8).write(to: url, options: .atomic)
            }
        }
        if let coordinationError { throw coordinationError }
        try result.get()
    }

    /// `text` is `types.json` as it is now, or nil when there's none. Nil when the file already declares the type.
    static func declaring(_ type: PropertyType, forKey key: String, in text: String?) throws(JSONObjectTextError) -> String? {
        var object = JSONObject()
        if let text {
            guard case .object(let parsed) = try? JSONParser.parse(text) else { throw .notAnObject }
            object = parsed
        }
        // Something else under `types` isn't Obsidian's, so it isn't replaced.
        if let existing = object["types"], existing.object == nil { throw .notAnObject }
        var types = object["types"]?.object ?? JSONObject()
        guard types[key]?.string != type.obsidianName else { return nil }
        types[key] = .string(type.obsidianName)
        object["types"] = .object(types)
        return OrderedJSON.object(object).stringified()
    }
}

extension OrderedJSON {
    /// What `JSON.stringify(value, null, 2)` writes, with no line break at the end.
    func stringified(indent: String = "") -> String {
        let inner = indent + "  "
        switch self {
        case .object(let object) where !object.isEmpty:
            let members = object.members.map { inner + Self.quoted($0.key) + ": " + $0.value.stringified(indent: inner) }
            return "{\n" + members.joined(separator: ",\n") + "\n" + indent + "}"
        case .array(let items) where !items.isEmpty:
            return "[\n" + items.map { inner + $0.stringified(indent: inner) }.joined(separator: ",\n") + "\n" + indent + "]"
        case .object: return "{}"
        case .array: return "[]"
        case .string(let string): return Self.quoted(string)
        case .unpairedString(let literal, _): return "\"" + literal + "\""
        case .number(let literal): return literal
        case .bool(let bool): return bool ? "true" : "false"
        case .null: return "null"
        }
    }
}
