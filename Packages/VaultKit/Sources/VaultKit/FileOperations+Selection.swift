import Foundation

/// What the file explorer works out before it moves or groups several rows at once, as Obsidian does.
extension FileOperations {
    /// `items` without the ones inside a folder that's among them too, since they go wherever that folder goes.
    public static func outermost(_ items: [VaultItem]) -> [VaultItem] {
        items.filter { item in
            !items.contains { $0.kind == .folder && item.path.hasPrefix($0.path + "/") }
        }
    }

    /// Whether `item` can go into the folder at `folder`, `""` for the vault folder. Anything can, except a folder
    /// going into itself or into a folder inside it.
    public static func canMove(_ item: VaultItem, into folder: String) -> Bool {
        !(item.kind == .folder && (folder == item.path || folder.hasPrefix(item.path + "/")))
    }

    /// The folders among `folders` that every one of `items` can go into, without the one they all sit in already.
    public static func destinations(for items: [VaultItem], among folders: [String]) -> [String] {
        folders.filter { folder in
            items.allSatisfy { canMove($0, into: folder) } && !items.allSatisfy { parent(of: $0.path) == folder }
        }
    }

    /// The deepest folder that holds every one of `items`, `""` for the vault folder. New Folder with Selection
    /// creates its folder there, so every item can move into it.
    public static func commonFolder(of items: [VaultItem]) -> String {
        let folders = outermost(items).map { parent(of: $0.path).split(separator: "/") }
        guard var common = folders.first else { return "" }
        for folder in folders.dropFirst() {
            common = Array(zip(common, folder).prefix { $0 == $1 }.map(\.0))
        }
        return common.joined(separator: "/")
    }
}
