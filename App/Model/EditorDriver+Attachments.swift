#if DEBUG
import AppKit
import VaultKit

extension EditorDriver {
    /// Steps that paste and drop files into the editor at the caret, through a pasteboard of their own so the user's
    /// clipboard stays as it is. `paste=PATH` copies a file as the Finder's Copy does, its URL with its name as text,
    /// and pastes it as Edit › Paste does. `pasteimage=PATH` puts only the file's picture on the pasteboard, as a
    /// screenshot does, which pastes as `Pasted image ….png`. `dropin=PATH` drags the file over the caret and drops
    /// it, through the text view's own drag methods (`drop=` drops on a sidebar folder). A PATH that starts with `/`
    /// can be any file the app can read, such as one in its container, and gets copied into the vault. Any other PATH
    /// is a vault file, which is linked where it is.
    /// Each step waits for the copy and prints `drive=attachment` lines: what went into the note, the files it named
    /// and what wasn't added, then the line the caret is on.
    static func driveAttachments(_ command: String, _ argument: String) async -> Bool {
        guard let textView, let inserter = (textView.delegate as? VisualEditor.Coordinator)?.attachments,
              let root = vault?.root else {
            print("drive=error no editor")
            return false
        }
        let url = argument.hasPrefix("/") ? URL(filePath: argument) : root.appending(path: argument)
        textView.window?.makeFirstResponder(textView)
        let before = inserter.lastOperation

        switch command {
        case "paste", "pasteimage":
            let pasteboard = NSPasteboard.withUniqueName()
            defer { pasteboard.releaseGlobally() }
            pasteboard.clearContents()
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
            guard inserter.paste(textView.pasteKind(on: pasteboard), from: pasteboard) else {
                print("drive=attachment left to the text view")
                return true
            }
        case "dropin":
            guard let window = textView.window else {
                print("drive=error no window")
                return false
            }
            let caret = textView.firstRect(forCharacterRange: textView.selectedRange(), actualRange: nil)
            let point = window.convertPoint(fromScreen: NSPoint(x: caret.minX, y: caret.midY))
            let pasteboard = NSPasteboard.withUniqueName()
            defer { pasteboard.releaseGlobally() }
            pasteboard.clearContents()
            pasteboard.writeObjects([url as NSURL])
            let drag = StandInDrag(pasteboard: pasteboard, location: point, window: window)
            // Entering, as AppKit does, picks the drag's type among the registered ones.
            let operation = textView.draggingEntered(drag)
            print("drive=attachment operation=\(operation.rawValue)")
            guard !operation.isEmpty, textView.performDragOperation(drag) else {
                textView.draggingExited(drag)
                print("drive=attachment drop refused")
                return true
            }
            textView.concludeDragOperation(drag)
        default:
            return false
        }

        guard let operation = inserter.lastOperation, operation != before else {
            print("drive=attachment nothing started")
            return true
        }
        await operation.value
        print("drive=attachment \(inserter.lastReport)")
        let text = textView.string as NSString
        let line = text.lineRange(for: NSRange(location: min(textView.selectedRange().location, text.length), length: 0))
        print("drive=attachment line=\(text.substring(with: line).debugDescription)")
        return true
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
