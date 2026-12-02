#if DEBUG
import AppKit
import UniformTypeIdentifiers
import VaultKit

extension EditorDriver {
    static let attachmentSteps: Set<String> = ["paste", "pasteimage", "dropin", "dropimage", "dropwebimage", "droppromise"]

    /// Steps that paste and drop files into the editor at the caret, through a pasteboard of their own so the user's
    /// clipboard stays as it is. `paste=PATH` copies a file as the Finder's Copy does, its URL with its name as text,
    /// and pastes it as Edit › Paste does. `pasteimage=PATH` puts only the file's picture on the pasteboard, as a
    /// screenshot does, which pastes as `Pasted image ….png`. `dropin=PATH` drags the file over the caret and drops
    /// it, through the text view's own drag methods (`drop=` drops on a sidebar folder). A PATH that starts with `/`
    /// can be any file the app can read, such as one in its container, and gets copied into the vault. Any other PATH
    /// is a vault file, which is linked where it is.
    ///
    /// Three more drops carry no file URL. `dropimage=PATH` drags only the file's picture, as PNG or JPEG data when
    /// the file is one and as TIFF otherwise. `dropwebimage=PATH` drags the picture with a web address, as text and as
    /// an `<img>`, the way a browser drags an image. `droppromise=PATH` drags another app's promise of the file, as
    /// Photos and Mail drag a photo or an attachment. AppKit calls in a promise only during a drag the pointer makes,
    /// so after the editor accepts the drag, the step writes PATH into a folder of its own, as that app would, and
    /// adds it from there. It also prints whether that folder was removed afterwards. `droppromise=PATH>URL` adds a web
    /// address to the drag, as its link and its text, which goes in as text unless PATH is a picture.
    /// Each step waits for the copy and prints `drive=attachment` lines: what went into the note, the files it named
    /// and what wasn't added, then the line the caret is on.
    static func driveAttachments(_ command: String, _ argument: String) async -> Bool {
        guard let textView, let inserter = (textView.delegate as? VisualEditor.Coordinator)?.attachments,
              let root = vault?.root else {
            print("drive=error no editor")
            return false
        }
        // `droppromise=PATH>URL` drags a web address with the promise.
        let parts = argument.split(separator: ">", maxSplits: 1).map(String.init)
        let path = parts.first ?? ""
        let url = path.hasPrefix("/") ? URL(filePath: path) : root.appending(path: path)
        textView.window?.makeFirstResponder(textView)
        let before = inserter.lastOperation
        let pasteboard = NSPasteboard(name: .init("obsidian-swift-test-attachment-\(ProcessInfo.processInfo.processIdentifier)"))
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()

        switch command {
        case "paste", "pasteimage":
            if command == "paste" {
                let item = NSPasteboardItem()
                item.setString(url.absoluteString, forType: .fileURL)
                item.setString(url.lastPathComponent, forType: .string)
                pasteboard.writeObjects([item])
            } else {
                guard let data = try? Data(contentsOf: url) else {
                    print("drive=error can't read: \(argument)")
                    return false
                }
                if url.pathExtension.lowercased() == "png" {
                    pasteboard.setData(data, forType: .png)
                } else if let tiff = NSImage(data: data)?.tiffRepresentation {
                    pasteboard.setData(tiff, forType: .tiff)
                }
            }
            print("drive=attachment canpaste=\(inserter.canPaste(from: pasteboard))")
            guard inserter.paste(textView.pasteKind(on: pasteboard, analysis: textView.pasteAnalysis()), from: pasteboard) else {
                print("drive=attachment left to the text view")
                return true
            }
        case "dropin", "dropimage", "dropwebimage", "droppromise":
            guard let window = textView.window else {
                print("drive=error no window")
                return false
            }
            switch command {
            case "dropin":
                pasteboard.writeObjects([url as NSURL])
            case "droppromise":
                let promise = StandInPromise(source: url)
                pendingPromise = promise
                pasteboard.writeObjects([NSFilePromiseProvider(fileType: promise.fileType, delegate: promise)])
                if parts.count > 1 {
                    pasteboard.setString(parts[1], forType: .URL)
                    pasteboard.setString(parts[1], forType: .string)
                }
            default:
                guard let (data, type) = picture(at: url) else {
                    print("drive=error can't read a picture: \(argument)")
                    return false
                }
                pasteboard.setData(data, forType: type)
                if command == "dropwebimage" {
                    let address = "https://example.com/images/" + url.lastPathComponent
                    pasteboard.setString(address, forType: .URL)
                    pasteboard.setString(address, forType: .string)
                    pasteboard.setString(#"<img src="\#(address)">"#, forType: .html)
                }
            }
            // A drag's pointer is over the visible text, and the text view finds places only there.
            textView.scrollRangeToVisible(textView.selectedRange())
            let caret = textView.firstRect(forCharacterRange: textView.selectedRange(), actualRange: nil)
            let point = window.convertPoint(fromScreen: NSPoint(x: caret.minX, y: caret.midY))
            let drag = StandInDrag(pasteboard: pasteboard, location: point, window: window)
            // Entering, as AppKit does, picks the drag's type among the registered ones.
            let operation = textView.draggingEntered(drag)
            print("drive=attachment operation=\(operation.rawValue)")
            let drop = AttachmentInserter.drop(from: pasteboard, convertingHTML: textView.convertsPastedHTML)
            if drop == .promisedFiles, !operation.isEmpty {
                textView.draggingExited(drag)
                guard let folder = writePromise(of: url) else { return false }
                inserter.dropWrittenPromises([folder.appending(path: url.lastPathComponent)], in: folder, at: textView.convert(point, from: nil))
                await inserter.lastOperation?.value
                print("drive=attachment promisefolder=\(FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)) ? "left" : "removed")")
            } else if operation.isEmpty || !textView.performDragOperation(drag) {
                textView.draggingExited(drag)
                print("drive=attachment drop refused")
                return true
            } else {
                textView.concludeDragOperation(drag)
            }
        default:
            return false
        }

        if let operation = inserter.lastOperation, operation != before {
            await operation.value
            print("drive=attachment \(inserter.lastReport)")
        } else {
            print("drive=attachment nothing started")
        }
        let text = textView.string as NSString
        let line = text.lineRange(for: NSRange(location: min(textView.selectedRange().location, text.length), length: 0))
        print("drive=attachment line=\(text.substring(with: line).debugDescription)")
        return true
    }

    /// The promise `droppromise` drags, kept until the next one, since its provider holds it weakly.
    private static var pendingPromise: StandInPromise?

    /// Writes the file at `url` into a new folder, as the app that promised it would, and returns the folder.
    private static func writePromise(of url: URL) -> URL? {
        let folder = FileManager.default.temporaryDirectory.appending(path: "Dropped files \(UUID().uuidString)", directoryHint: .isDirectory)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: url, to: folder.appending(path: url.lastPathComponent))
            return folder
        } catch {
            print("drive=error can't write the promised file: \(error.localizedDescription)")
            return nil
        }
    }

    /// The picture in the file at `url`, as PNG or JPEG data when the file is one and as TIFF otherwise.
    private static func picture(at url: URL) -> (Data, NSPasteboard.PasteboardType)? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        switch UTType(filenameExtension: url.pathExtension) {
        case .png?: return (data, .png)
        case .jpeg?: return (data, .init(UTType.jpeg.identifier))
        default: return NSImage(data: data)?.tiffRepresentation.map { ($0, .tiff) }
        }
    }
}

/// Another app's promise to write a file, as Photos and Mail drag one. It copies `source` where the drop asks.
final class StandInPromise: NSObject, NSFilePromiseProviderDelegate {
    nonisolated let source: URL

    init(source: URL) {
        self.source = source
    }

    var fileType: String {
        (UTType(filenameExtension: source.pathExtension) ?? .data).identifier
    }

    nonisolated func filePromiseProvider(_ filePromiseProvider: NSFilePromiseProvider, fileNameForType fileType: String) -> String {
        source.lastPathComponent
    }

    nonisolated func filePromiseProvider(
        _ filePromiseProvider: NSFilePromiseProvider, writePromiseTo url: URL, completionHandler: @escaping (Error?) -> Void
    ) {
        do {
            try FileManager.default.copyItem(at: source, to: url)
            completionHandler(nil)
        } catch {
            completionHandler(error)
        }
    }
}

/// A drag that holds `pasteboard` and sits at `location`, in window coordinates. Without a `source` it comes from
/// outside the app. `mask` is what the source allows after the modifier keys narrow it, as AppKit hands it to the
/// destination.
final class StandInDrag: NSObject, NSDraggingInfo {
    let draggingPasteboard: NSPasteboard
    let draggingLocation: NSPoint
    let draggingDestinationWindow: NSWindow?
    let draggingSource: Any?
    let draggingSourceOperationMask: NSDragOperation

    init(pasteboard: NSPasteboard, location: NSPoint, window: NSWindow, source: Any? = nil, mask: NSDragOperation = [.copy, .link, .generic]) {
        draggingPasteboard = pasteboard
        draggingLocation = location
        draggingDestinationWindow = window
        draggingSource = source
        draggingSourceOperationMask = mask
    }

    var draggedImageLocation: NSPoint { draggingLocation }
    var draggedImage: NSImage? { nil }
    var draggingSequenceNumber: Int { 0 }
    var draggingFormation: NSDraggingFormation = .default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }

    func slideDraggedImage(to screenPoint: NSPoint) {}
    func enumerateDraggingItems(
        options enumOpts: NSDraggingItemEnumerationOptions = [], for view: NSView?, classes classArray: [AnyClass],
        searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:],
        using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void
    ) {}
    func resetSpringLoading() {}
}
#endif
