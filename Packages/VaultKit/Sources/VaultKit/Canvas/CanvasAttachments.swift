import Foundation

/// Where a file dropped on a canvas from outside the vault is copied to, as Obsidian does with attachments.
public enum CanvasAttachments {
    /// The vault folder for new attachments, from the `attachmentFolderPath` setting, for a file dropped on the
    /// canvas at `canvasPath`. `""` is the vault folder. `/` or nothing means the vault folder, `./` the canvas's
    /// folder, `./name` a folder inside it, and any other path a folder from the vault's root.
    public static func folder(setting: String, canvasPath: String) -> String {
        let setting = setting.trimmingCharacters(in: .whitespaces)
        let canvasFolder = canvasPath.split(separator: "/").dropLast().joined(separator: "/")
        if setting == "." || setting.hasPrefix("./") {
            let inside = setting.dropFirst(setting == "." ? 1 : 2).split(separator: "/").joined(separator: "/")
            return [canvasFolder, inside].filter { !$0.isEmpty }.joined(separator: "/")
        }
        return setting.split(separator: "/").joined(separator: "/")
    }

    /// `name`, or `name 1.ext`, `name 2.ext` and so on, the first that `exists` says is free.
    public static func availableName(for name: String, exists: (String) -> Bool) -> String {
        guard exists(name) else { return name }
        let base = (name as NSString).deletingPathExtension
        let fileExtension = (name as NSString).pathExtension
        var counter = 1
        while true {
            let candidate = fileExtension.isEmpty ? "\(base) \(counter)" : "\(base) \(counter).\(fileExtension)"
            if !exists(candidate) { return candidate }
            counter += 1
        }
    }
}
