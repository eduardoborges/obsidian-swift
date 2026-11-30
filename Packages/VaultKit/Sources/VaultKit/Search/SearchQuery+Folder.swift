import Foundation

extension SearchQuery {
    /// What Search in Folder types: a `path:` term that finds the files inside `folder` and in the folders under
    /// it, and nothing in a folder whose name only ends the same way. `folder` is a vault path, like `Áreas/Saúde`.
    public static func folderTerm(_ folder: String) -> String {
        // Escaping also covers the slashes, which would otherwise end the pattern.
        "path:/^\(NSRegularExpression.escapedPattern(for: folder + "/"))/"
    }
}
