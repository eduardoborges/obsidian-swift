import Foundation
import VaultKit

/// Snapping and read-only, which Obsidian keeps outside the `.canvas` file, so the app keeps them in its own
/// settings rather than guess where Obsidian stores them.
enum CanvasSettings {
    private static let gridKey = "canvasSnapsToGrid"
    private static let objectsKey = "canvasSnapsToObjects"
    private static let readOnlyKey = "canvasReadOnlyFiles"

    static var snapsToGrid: Bool {
        get { UserDefaults.standard.object(forKey: gridKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: gridKey) }
    }

    static var snapsToObjects: Bool {
        get { UserDefaults.standard.object(forKey: objectsKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: objectsKey) }
    }

    /// Read-only goes with the canvas's file, by its full path.
    static func isReadOnly(_ url: URL) -> Bool {
        readOnlyFiles.contains(url.standardizedFileURL.path(percentEncoded: false))
    }

    static func setReadOnly(_ isReadOnly: Bool, for url: URL) {
        var files = readOnlyFiles
        let path = url.standardizedFileURL.path(percentEncoded: false)
        if isReadOnly { files.insert(path) } else { files.remove(path) }
        UserDefaults.standard.set(files.sorted(), forKey: readOnlyKey)
    }

    private static var readOnlyFiles: Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: readOnlyKey) ?? [])
    }
}

/// Something edited in place on the board.
enum CanvasEditTarget: Equatable {
    /// A text card's Markdown.
    case card(String)
    /// A connection's label.
    case edgeLabel(String)
    /// A group's name.
    case groupLabel(String)
}

/// What a drag on the board does, decided when it starts.
enum CanvasGesture {
    /// A press on a node that hasn't moved far yet: a click, unless it turns into a drag that moves the node.
    /// `start` is in view points.
    case press(node: String, start: CGPoint, wasSelected: Bool)
    case move(CanvasMove)
    /// `start` and `frame` are in canvas units.
    case resize(node: String, handle: CanvasHandle, start: CGPoint, frame: CGRect, base: CanvasFile)
    /// `start` is in canvas units. `base` is the selection to add to, with Shift.
    case marquee(start: CGPoint, base: Set<String>)
    case connect(from: String, side: CanvasSide)
}

/// Cards on their way across the board.
struct CanvasMove {
    /// Where the drag started, in canvas units.
    let start: CGPoint
    /// The canvas before the drag, with the copies when Option duplicates.
    let base: CanvasFile
    /// What Undo goes back to: the canvas before the copies, too.
    let before: CanvasFile
    /// The selection before the copies took it.
    let selectionBefore: Set<String>
    /// The cards that move, with what's inside the groups among them.
    let moving: Set<String>
    /// Around what moves, which snaps as one.
    let bounds: CGRect
    /// The cards that stay, which the moving ones can line up with.
    let others: [CGRect]
    let actionName: String
}

/// A connection being dragged out of a card's side, to another card or to empty canvas.
struct CanvasPendingConnection: Equatable {
    let from: String
    let side: CanvasSide
    /// Where the pointer is, in canvas units.
    var point: CGPoint
    /// The node under the pointer and the side the connection would meet.
    var target: (node: String, side: CanvasSide)?

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.from == rhs.from && lhs.side == rhs.side && lhs.point == rhs.point
            && lhs.target?.node == rhs.target?.node && lhs.target?.side == rhs.target?.side
    }
}

/// The files a picker lists.
enum CanvasFileChoice: Equatable {
    /// Notes, bases and canvases, for Add Note from Vault.
    case notes
    /// Images, PDFs, audio, video and other attachments, for Add Media from Vault.
    case media
    /// Images, for a group's background.
    case images

    func includes(_ item: VaultItem) -> Bool {
        switch self {
        case .notes: item.kind == .note || item.kind == .base || item.kind == .canvas
        case .media: item.kind == .attachment
        case .images: item.kind == .attachment && EmbedKind(file: item) == .image
        }
    }

    /// The choice that holds a file card's file, which Swap File offers more of.
    init(file: VaultItem) {
        self = file.kind == .attachment ? .media : .notes
    }
}

/// A sheet over the board that asks for what to add or change.
enum CanvasSheet: Identifiable, Equatable {
    /// Files to add as cards around a canvas point.
    case addFiles(CanvasFileChoice, at: CGPoint)
    /// Another file for a file card.
    case swapFile(node: String, CanvasFileChoice)
    /// An image for a group's background.
    case background(group: String)
    /// A web page card's address, added around a canvas point.
    case webPage(at: CGPoint)
    /// A new address for a web page card.
    case changeAddress(node: String)
    /// The name of the note a text card becomes.
    case convertToFile(node: String)
    /// The heading or block a note card shows.
    case narrow(node: String)
    /// The node a new connection from this one goes to.
    case connect(from: String)
    /// Export as Image's choices and preview.
    case exportImage

    var id: String {
        switch self {
        case .addFiles(let choice, let point): "add-\(choice)-\(point.x),\(point.y)"
        case .swapFile(let node, _): "swap-\(node)"
        case .background(let group): "background-\(group)"
        case .webPage(let point): "page-\(point.x),\(point.y)"
        case .changeAddress(let node): "address-\(node)"
        case .convertToFile(let node): "convert-\(node)"
        case .narrow(let node): "narrow-\(node)"
        case .connect(let node): "connect-\(node)"
        case .exportImage: "export-image"
        }
    }
}
