import Foundation

extension BaseFile {
    /// What a new base holds: one table view, which lists every file in the vault until it gets filters.
    public static let newBaseText = "views:\n  - type: table\n    name: Table\n"

    /// Creates `Untitled.base` in `folder`, or `Untitled 1.base` and so on when the name is taken, the way new
    /// notes are named.
    public static func createUntitled(in folder: URL) throws -> URL {
        var name = "Untitled.base"
        var counter = 1
        while FileManager.default.fileExists(atPath: folder.appending(path: name).path) {
            name = "Untitled \(counter).base"
            counter += 1
        }
        let url = folder.appending(path: name)
        try Data(newBaseText.utf8).write(to: url, options: .withoutOverwriting)
        return url
    }
}
