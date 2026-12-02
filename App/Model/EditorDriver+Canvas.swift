#if DEBUG
import AppKit
import VaultKit
import WebKit

extension EditorDriver {
    /// The canvas on screen.
    static weak var canvas: CanvasViewer?

    /// Steps for the canvas board, as `canvas=ACTION`. `fit`, `selection`, `in`, `out` and `reset` zoom as the
    /// View menu does, and `zoom:PERCENT` zooms to that level. `pan:DX,DY` moves the board by that many points,
    /// as a scroll does. `select:ID` selects a card, group or connection, and `select:ID,ID` several of them.
    /// `open:ID` opens a file card's file as a double-click does, and `load:ID` loads a link card's page.
    /// `click:X,Y` clicks the board at that point of the window, counted from its top left, and `click:X,Y,2`
    /// double-clicks, both through the board's own event handling.
    /// `wheel:X,Y,DY` scrolls a trackpad's DY points there, and `wheel:X,Y,DY,cmd` holds ⌘ to zoom. A scroll the
    /// board passes on scrolls the card there.
    /// `key:NAME` sends `tab`, `shift-tab`, `control-tab`, `escape`, `return` or `option-left`, `-right`, `-up`
    /// or `-down` to the window as the keyboard would, to whatever has the keyboard, so `click` the board first.
    /// `stress:COUNT` writes `Stress.canvas` with that many cards and edges at the vault's root and opens it.
    ///
    /// Editing: `add` adds a text card in the middle of the view as the toolbar does (`click:X,Y,2` on empty
    /// canvas does it through a double-click), `type:TEXT` types into the card being edited and `end` ends the
    /// edit. `edit:ID` edits a text card as its Edit menu item does. The card's editor is the note editor, so the
    /// editor steps (`after=`, `type=`, `suggest`, `format=`, `undo` and the rest) reach it too. `editor` prints the
    /// card editor's frame, magnification, visible area, text view frame, text width and insets, whether its scroller
    /// shows and its VoiceOver label.
    /// `drag:X1,Y1,X2,Y2` drags the mouse between two points of the window through the board's own
    /// handling, which moves a card, resizes it from its border, connects from a side's handle or draws a
    /// selection box; a fifth value `shift`, `option` or `command` holds that key. `selectall` and `delete` send
    /// Select All and Delete to whatever has the keyboard, so `click` the board first. `duplicate`, `group`,
    /// `color:N` (0 for none), `align:left|center|right|top|middle|bottom`, `undo`, `redo` and `save` do what
    /// the menus do, `readonly:on|off` sets Read-Only, `snap:grid|objects|none` sets snapping, and
    /// `label:EDGE,TEXT` gives a connection a label. `nodes` prints every node's id, type and frame, and
    /// every edge's ends, as the canvas holds them now. `conflict` moves the first card and, before the move
    /// saves, changes the file on disk, so the conflict banner shows. `quit` posts the notification the app gets
    /// as it quits, without quitting, and prints each conflicted copy next to the canvas; run it last.
    /// `connect:FROM,TO` connects two nodes as Connect To… does, and `resize:DW,DH` resizes the selection as
    /// Canvas › Size does; `key:option-right` and the other Option-arrows resize it through the board's keys.
    /// `addfile:PATH` adds a card for a vault file in the middle of the view, as the sheet of Add Note from Vault
    /// does, without ending an edit in place first, so `add`, `type:abc`, `addfile:Bem-vindo.md` and `undo` show
    /// whether Undo takes back the card alone.
    /// `drop:PATH` drops a file or folder in the middle of the board as Finder would, by its path in the vault or
    /// an absolute one.
    /// `export:whole,2` or `export:visible,1,private` writes the picture Export as Image would save (see
    /// `exportImage`), and `exportsheet` opens Export as Image's sheet.
    /// `narrow:ID,SUBPATH` points a note card at `#Heading` or `#^id`, as Narrow to Heading or Block… does, or at
    /// the whole note when SUBPATH is empty. `card:ID` prints what a note card shows: its top-level blocks, or the
    /// message for a heading or block the note doesn't have.
    /// `copy`, `cut` and `paste` do what Edit › Cut, Copy and Paste do on the board, through a pasteboard of the
    /// driver's own (see `driveCanvasClipboard`).
    /// Every step prints `drive=canvas` with the zoom, the board's size next to the window's size and minimum
    /// size, the center, the cards on screen, the selection and what has the keyboard (`page` for a web page
    /// in a card, `KeyViewProxy` for the board).
    static func driveCanvas(_ argument: String) async -> Bool {
        let (action, value) = split(argument, separator: ":")
        if action == "stress" {
            guard await writeStressCanvas(count: Int(value) ?? 1000) else { return false }
            printCanvasState()
            return true
        }
        guard let viewer = canvas, let scene = viewer.scene else {
            print("drive=error no canvas")
            return false
        }
        if action == "export" {
            return await exportImage(viewer, value)
        }
        if action == "card" {
            return await printNoteCard(viewer, id: value)
        }
        if let handled = await driveCanvasClipboard(viewer, action: action, value: value) {
            guard handled else { return fail(argument) }
            printCanvasState()
            return true
        }
        if action == "editor" {
            // A canvas card's editor is a note editor, the one the editor steps reach.
            guard let textView = textView ?? CanvasInputView.current?.window?.firstResponder as? NSTextView,
                  let scrollView = textView.enclosingScrollView, viewer.editing != nil else { return fail(argument) }
            func describe(_ rect: CGRect) -> String {
                "\(Int(rect.minX)),\(Int(rect.minY)) \(Int(rect.width))x\(Int(rect.height))"
            }
            let container = textView.textContainer.map { "\(Int($0.size.width))" } ?? "none"
            print("drive=canvas-editor frame=\(describe(scrollView.frame)) magnification=\(scrollView.magnification) clip=\(describe(scrollView.contentView.bounds)) text=\(describe(textView.frame)) container=\(container) inset=\(textView.textContainerInset.width),\(textView.textContainerInset.height) scroller=\(scrollView.verticalScroller?.isHidden == false ? "shown" : "hidden") label=\(textView.accessibilityLabel() ?? "none")")
            return true
        }
        if action == "type" {
            guard let textView = CanvasInputView.current?.window?.firstResponder as? NSTextView, viewer.editing != nil
            else { return fail(argument) }
            for character in value {
                textView.insertText(String(character), replacementRange: NSRange(location: NSNotFound, length: 0))
                // The editor's typing rules, like `- ` starting a list, apply on the next turn of the main queue.
                try? await Task.sleep(for: .milliseconds(30))
            }
            try? await Task.sleep(for: .milliseconds(300))
            printCanvasState()
            return true
        }
        if let handled = driveCanvasEditing(viewer, action: action, value: value) {
            guard handled else { return fail(argument) }
            try? await Task.sleep(for: .milliseconds(300))
            printCanvasState()
            return true
        }
        switch action {
        case "fit": viewer.zoomToFit()
        case "selection": viewer.zoomToSelection()
        case "in": viewer.zoomIn()
        case "out": viewer.zoomOut()
        case "reset": viewer.resetZoom()
        case "zoom":
            guard let percent = Double(value) else { return fail(argument) }
            viewer.setZoom(percent / 100)
        case "pan":
            let numbers = value.split(separator: ",").compactMap { Double($0) }
            guard numbers.count == 2 else { return fail(argument) }
            viewer.pan(by: CGSize(width: numbers[0], height: numbers[1]))
        case "select":
            let ids = value.split(separator: ",").map(String.init)
            let nodes = ids.filter { scene.node(withID: $0) != nil }
            let edges = ids.filter { scene.canvas.edge(withID: $0) != nil }
            guard !ids.isEmpty, nodes.count + edges.count == ids.count else { return fail(argument) }
            viewer.selectedNodes = Set(nodes)
            viewer.selectedEdges = Set(edges)
        case "open", "load":
            guard let node = scene.node(withID: value) else { return fail(argument) }
            if action == "open" {
                viewer.open(node)
            } else {
                viewer.setLive(node.id, true)
            }
        case "click":
            let numbers = value.split(separator: ",").compactMap { Int($0) }
            guard numbers.count >= 2 else { return fail(argument) }
            click(at: CGPoint(x: numbers[0], y: numbers[1]), count: numbers.count > 2 ? numbers[2] : 1)
        case "wheel":
            let parts = value.split(separator: ",")
            let numbers = parts.prefix(3).compactMap { Int($0) }
            guard numbers.count == 3 else { return fail(argument) }
            scroll(at: CGPoint(x: numbers[0], y: numbers[1]), by: numbers[2], command: parts.count > 3 && parts[3] == "cmd")
        case "key":
            guard sendKey(value) else { return fail(argument) }
        case "exportsheet":
            viewer.sheet = .exportImage
        case "info":
            break
        default:
            return fail(argument)
        }
        // Zooming animates for a quarter of a second.
        try? await Task.sleep(for: .milliseconds(400))
        printCanvasState()
        return true
    }

    /// `export:AREA,SCALE[,private]` draws the picture Export as Image saves, of the `whole` canvas or the
    /// `visible` area, at SCALE, with privacy mode for `private`, in the app's appearance, and writes it to
    /// `canvas-export.png` in the app's temporary folder, inside its container.
    private static func exportImage(_ viewer: CanvasViewer, _ value: String) async -> Bool {
        let parts = value.split(separator: ",").map(String.init)
        guard let vault, let scene = viewer.scene, parts.count >= 2, let scale = Double(parts[1]) else { return fail("export:\(value)") }
        let area: CanvasImageExport.Area = parts[0] == "visible" ? .visibleArea : .wholeCanvas
        guard let export = CanvasPictureRenderer.export(area, scale: scale, viewer: viewer) else {
            print("drive=export nothing to export")
            return true
        }
        let content = await CanvasStillContent.load(scene.nodes, viewer: viewer)
        let isDark = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        guard let picture = CanvasPictureRenderer.render(
            export, area: area, scene: scene, content: content, hidesText: parts.contains("private"),
            colorScheme: isDark ? .dark : .light, vault: vault, viewport: viewer.viewport
        ) else { return fail("export:\(value)") }
        let url = FileManager.default.temporaryDirectory.appending(path: "canvas-export.png")
        do {
            try picture.png.write(to: url, options: .atomic)
        } catch {
            print("drive=error export: \(error.localizedDescription)")
            return false
        }
        print("drive=export \(url.path(percentEncoded: false)) \(Int(picture.pixelSize.width))x\(Int(picture.pixelSize.height)) \(picture.png.count) bytes reduced=\(export.isReduced)")
        return true
    }

    private static func printNoteCard(_ viewer: CanvasViewer, id: String) async -> Bool {
        guard case .file(let path, let subpath)? = viewer.scene?.node(withID: id)?.content, let file = viewer.file(atPath: path),
              let text = await viewer.text(of: file) else { return fail("card:\(id)") }
        let shown = switch viewer.noteCard(path, subpath: subpath, text: text) {
        case .blocks(let blocks): "blocks=" + blocks.map(summary).joined(separator: ", ")
        case .missing(let part): "missing=\(part.missingMessage)"
        }
        print("drive=canvas-card \(id) subpath=\(subpath ?? "none") \(shown)")
        return true
    }

    /// A top-level block in a few words, as `h2 "Fase 1"` or `list(3)`.
    private static func summary(_ block: Block) -> String {
        switch block {
        case .heading(let level, let runs): "h\(level) \"\(runs.plainText)\""
        case .paragraph(let runs): "p \"\(runs.plainText.prefix(40))\""
        case .list(let list): "list(\(list.items.count))"
        case .quote(let blocks): "quote(\(blocks.map(summary).joined(separator: ", ")))"
        case .anchored(_, let inner): summary(inner)
        default: String(String(describing: block).prefix { $0.isLetter })
        }
    }

    private static func fail(_ argument: String) -> Bool {
        print("drive=error canvas: \(argument)")
        return false
    }

    private static func split(_ text: String, separator: Character) -> (String, String) {
        guard let index = text.firstIndex(of: separator) else { return (text, "") }
        return (String(text[..<index]), String(text[text.index(after: index)...]))
    }

    static func printCanvasState() {
        guard let viewer = canvas else {
            print("drive=canvas none")
            return
        }
        let visible = viewer.visible
        let viewport = viewer.viewport
        let live = viewer.liveLinks.sorted().joined(separator: ",")
        let selection = (viewer.selectedNodes.sorted() + viewer.selectedEdges.sorted().map { "edge:" + $0 }).joined(separator: ",")
        let editing = switch viewer.editing {
        case .card(let id): "card:\(id)"
        case .edgeLabel(let id): "label:\(id)"
        case .groupLabel(let id): "group:\(id)"
        case nil: "none"
        }
        let window = CanvasInputView.current?.window
        let windowSize = window.map { "\(Int($0.frame.width))x\(Int($0.frame.height))" } ?? "none"
        let minimum = window.map { "\(Int($0.contentMinSize.width))x\(Int($0.contentMinSize.height))" } ?? "none"
        print(
            "drive=canvas file=\(viewer.item.path) zoom=\(Int((viewport.zoom * 100).rounded()))%"
                + " size=\(Int(viewer.size.width))x\(Int(viewer.size.height)) window=\(windowSize) window-min=\(minimum)"
                + " center=\(Int(viewport.center.x)),\(Int(viewport.center.y))"
                + " cards=\(visible.cards.count) groups=\(visible.groups.count) edges=\(visible.edges.count)"
                + " content=\(visible.showsContent) selection=\(selection.isEmpty ? "none" : selection) live=\(live.isEmpty ? "none" : live)"
                + " editing=\(editing) editable=\(viewer.isEditable) dirty=\(viewer.document.isDirty) conflict=\(viewer.document.hasConflict)"
                + " undo=\(viewer.undoManager?.undoActionName ?? "none")"
                + " problems=\(viewer.scene?.canvas.problems.count ?? 0) keyboard=\(keyboardOwner(in: window))"
        )
    }

    /// What has the keyboard: a web page in a card, a text view, or the type of whatever else does.
    private static func keyboardOwner(in window: NSWindow?) -> String {
        guard let responder = window?.firstResponder else { return "none" }
        var view = responder as? NSView
        while let current = view {
            if current is WKWebView { return "page" }
            view = current.superview
        }
        return responder is NSText ? "text" : String(describing: type(of: responder))
    }

    /// Sends a click at a point of the window through the board's handler first, then the window, as a real
    /// click goes.
    private static func click(at point: CGPoint, count: Int) {
        guard let window = NSApp.windows.first(where: \.isVisible) else { return }
        let height = window.contentView?.frame.height ?? 0
        let location = NSPoint(x: point.x, y: height - point.y)
        for clickCount in 1...max(count, 1) {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                guard let event = NSEvent.mouseEvent(
                    with: type, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clickCount, pressure: 1
                ) else { continue }
                let remaining: NSEvent? = if let board = CanvasInputView.current { board.handle(event) } else { event }
                if let remaining {
                    window.sendEvent(remaining)
                }
            }
        }
    }

    /// A trackpad scroll at a point of the window. The board's routing sees it first, and what the board passes on
    /// goes to the view under the point, which scrolls the card there as a real scroll would.
    private static func scroll(at point: CGPoint, by delta: Int, command: Bool) {
        guard let board = CanvasInputView.current, let window = board.window,
              let made = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: Int32(delta), wheel2: 0, wheel3: 0) else { return }
        made.flags = command ? .maskCommand : []
        let height = window.contentView?.frame.height ?? 0
        let location = NSPoint(x: point.x, y: height - point.y)
        // An event made in code belongs to no window, so its location in the window is its place on screen.
        made.location = CGPoint(x: location.x, y: (NSScreen.screens.first?.frame.height ?? 0) - location.y)
        guard let event = NSEvent(cgEvent: made) else { return }
        guard let remaining = board.route(event, at: board.convert(location, from: nil)) else {
            print("drive=canvas wheel moved the board")
            return
        }
        print("drive=canvas wheel went to a card")
        window.contentView?.hitTest(location)?.scrollWheel(with: remaining)
    }

    /// A key press as AppKit delivers it: Shift-Tab, for one, comes as U+0019 rather than a tab.
    private static func sendKey(_ name: String) -> Bool {
        let keys: [String: (code: UInt16, characters: String, flags: NSEvent.ModifierFlags)] = [
            "tab": (48, "\t", []),
            "shift-tab": (48, "\u{19}", [.shift]),
            "control-tab": (48, "\t", [.control]),
            "escape": (53, "\u{1b}", []),
            "return": (36, "\r", []),
            "option-left": (123, "\u{F702}", [.option, .function, .numericPad]),
            "option-right": (124, "\u{F703}", [.option, .function, .numericPad]),
            "option-down": (125, "\u{F701}", [.option, .function, .numericPad]),
            "option-up": (126, "\u{F700}", [.option, .function, .numericPad]),
        ]
        guard let key = keys[name], let window = CanvasInputView.current?.window else { return false }
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: key.flags, timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: key.characters,
                charactersIgnoringModifiers: key.characters, isARepeat: false, keyCode: key.code
            ) else { return false }
            window.sendEvent(event)
        }
        return true
    }

    /// The pasteboard the clipboard steps use instead of the user's. A named pasteboard outlives the app, so each run
    /// starts with it empty.
    private static let canvasPasteboard: NSPasteboard = {
        let pasteboard = NSPasteboard(name: .init("obsidian-swift-test-canvas"))
        pasteboard.clearContents()
        return pasteboard
    }()

    /// The clipboard steps, on the driver's own pasteboard. `copy`, `cut` and `paste` call what Edit › Copy, Cut and
    /// Paste call on the board, and `paste` waits for a pasted picture to be saved. `cliptext:TEXT` puts text on the
    /// pasteboard, `clipimage:PATH` a file's picture as a screenshot leaves one, `clipfile:PATH` a file as the
    /// Finder's Copy does (a vault path, or an absolute one), and `clipcanvas:JSON` cards as Obsidian's Copy leaves
    /// them. `clipaddtext:TEXT` adds text to what the pasteboard already holds, as a browser's Copy Image leaves the
    /// picture's address beside it. `clip` prints what the pasteboard holds, and `cliproute` prints which responder
    /// Cut, Copy and Paste reach from what has the keyboard and whether their menu items are on, without running
    /// them. `nil` for a step that isn't one of them.
    private static func driveCanvasClipboard(_ viewer: CanvasViewer, action: String, value: String) async -> Bool? {
        let pasteboard = canvasPasteboard
        switch action {
        case "copy":
            viewer.copySelection(to: pasteboard)
        case "cut":
            viewer.cutSelection(to: pasteboard)
        case "paste":
            viewer.paste(from: pasteboard)
            await viewer.pictureImport?.value
        case "cliptext":
            pasteboard.clearContents()
            pasteboard.setString(value, forType: .string)
        case "clipaddtext":
            pasteboard.setString(value, forType: .string)
        case "clipcanvas":
            pasteboard.clearContents()
            pasteboard.setData(ChromiumCustomData.encode([(type: CanvasClipboard.type, data: value)]), forType: CanvasViewer.customDataType)
        case "clipimage", "clipfile":
            guard let root = vault?.root else { return false }
            let url = value.hasPrefix("/") ? URL(filePath: value) : root.appending(path: value)
            pasteboard.clearContents()
            if action == "clipfile" {
                let item = NSPasteboardItem()
                item.setString(url.absoluteString, forType: .fileURL)
                item.setString(url.lastPathComponent, forType: .string)
                pasteboard.writeObjects([item])
            } else {
                guard let data = try? Data(contentsOf: url) else { return false }
                if url.pathExtension.lowercased() == "png" {
                    pasteboard.setData(data, forType: .png)
                } else if let tiff = NSImage(data: data)?.tiffRepresentation {
                    pasteboard.setData(tiff, forType: .tiff)
                }
            }
        case "clip":
            let types = pasteboard.types?.map(\.rawValue).joined(separator: ",") ?? "none"
            let canvas = pasteboard.data(forType: CanvasViewer.customDataType).flatMap(ChromiumCustomData.decode)?[CanvasClipboard.type]
            print("drive=clip types=\(types)")
            print("drive=clip canvas=\(canvas ?? "none")")
            print("drive=clip text=\(pasteboard.string(forType: .string)?.debugDescription ?? "none")")
        case "cliproute":
            let window = CanvasInputView.current?.window
            for (name, selector) in [("cut", #selector(NSText.cut(_:))), ("copy", #selector(NSText.copy(_:))), ("paste", #selector(NSText.paste(_:)))] {
                var responder = window?.firstResponder
                while let current = responder, !current.responds(to: selector) {
                    responder = current.nextResponder
                }
                // Validating the menu item doesn't run the command.
                let item = NSMenuItem(title: name, action: selector, keyEquivalent: "")
                let enabled = (responder as? NSUserInterfaceValidations)?.validateUserInterfaceItem(item)
                    ?? (responder as? NSMenuItemValidation)?.validateMenuItem(item)
                let owner = responder.map { String(describing: type(of: $0)).prefix { $0 != "<" } } ?? "none"
                print("drive=cliproute \(name) -> \(owner) enabled=\(enabled.map(String.init) ?? "unknown")")
            }
        default:
            return nil
        }
        return true
    }

    /// The editing steps. `nil` for a step that isn't one of them, `false` for one that couldn't run.
    private static func driveCanvasEditing(_ viewer: CanvasViewer, action: String, value: String) -> Bool? {
        let parts = value.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        switch action {
        case "add":
            viewer.addTextCard()
        case "edit":
            guard case .text? = viewer.scene?.node(withID: value)?.content else { return false }
            viewer.beginEditing(.card(value))
        case "end":
            viewer.endEditing()
        case "drag":
            let numbers = parts.prefix(4).compactMap { Double($0) }
            guard numbers.count == 4 else { return false }
            let flags: NSEvent.ModifierFlags = switch parts.count > 4 ? parts[4] : "" {
            case "shift": .shift
            case "option": .option
            case "command": .command
            default: []
            }
            drag(from: CGPoint(x: numbers[0], y: numbers[1]), to: CGPoint(x: numbers[2], y: numbers[3]), flags: flags)
        // Through the responder chain, as Edit › Select All and the Delete key go, so the board's handlers run.
        case "selectall":
            guard NSApp.sendAction(#selector(NSResponder.selectAll(_:)), to: nil, from: nil) else { return false }
        case "delete":
            guard NSApp.sendAction(#selector(NSText.delete(_:)), to: nil, from: nil) else { return false }
        case "duplicate": viewer.duplicateSelection()
        case "group": viewer.groupSelection()
        case "color":
            guard let number = Int(value) else { return false }
            viewer.setColor(CanvasColor.Preset(rawValue: number).map(CanvasColor.preset))
        case "align":
            guard let alignment = ["left": CanvasAlignment.left, "center": .center, "right": .right, "top": .top, "middle": .middle, "bottom": .bottom][value] else { return false }
            viewer.align(alignment)
        case "undo":
            guard viewer.undoManager?.canUndo == true else { return false }
            viewer.undoManager?.undo()
        case "redo":
            guard viewer.undoManager?.canRedo == true else { return false }
            viewer.undoManager?.redo()
        case "save":
            viewer.endEditing()
            viewer.document.saveIfNeeded()
        case "readonly":
            viewer.isReadOnly = value == "on"
        case "snap":
            viewer.snapsToGrid = value == "grid"
            viewer.snapsToObjects = value == "objects"
        case "label":
            guard parts.count >= 2 else { return false }
            viewer.beginEditing(.edgeLabel(parts[0]))
            viewer.labelDraft = parts.dropFirst().joined(separator: ",")
            viewer.endEditing()
        case "conflict":
            guard let first = viewer.document.canvas?.nodes.first, let text = viewer.document.snapshot?.canvas.text else { return false }
            viewer.edit("Move Card") { canvas in canvas.moveNodes([first.id], x: 20, y: 0) }
            // A line break at the end reads the same but makes other bytes, as an edit elsewhere would.
            guard (try? Data((text + "\n").utf8).write(to: viewer.item.url)) != nil else { return false }
            viewer.reload()
        case "connect":
            guard parts.count == 2 else { return false }
            viewer.connect(from: parts[0], to: parts[1])
        case "narrow":
            let subpath = parts.dropFirst().joined(separator: ",")
            viewer.narrow(parts[0], to: subpath.isEmpty ? nil : subpath)
        case "resize":
            let numbers = parts.compactMap { Int($0) }
            guard numbers.count == 2 else { return false }
            viewer.resizeSelection(width: numbers[0], height: numbers[1])
        case "addfile":
            guard let file = vault?.tree.item(atPath: value) else { return false }
            viewer.addFileCards([file], at: viewer.viewCenter)
        case "drop":
            guard let root = vault?.root else { return false }
            let url = value.hasPrefix("/") ? URL(filePath: value) : root.appending(path: value)
            let board = CGPoint(x: viewer.size.width / 2, y: viewer.size.height / 2)
            guard viewer.drop([url], atViewPoint: board) else { return false }
        case "quit":
            NotificationCenter.default.post(name: NSApplication.willTerminateNotification, object: NSApp)
            let folder = viewer.item.url.deletingLastPathComponent().path(percentEncoded: false)
            let names = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
            for name in names.filter({ $0.contains("(conflicted copy") }).sorted() {
                print("drive=canvas-copy \(name)")
            }
        case "nodes":
            guard let canvas = viewer.document.canvas else { return false }
            for node in canvas.nodes {
                print("drive=canvas-node \(node.id) \(node.type) \(node.x),\(node.y) \(node.width)x\(node.height) color=\(node.color?.rawValue ?? "none")")
            }
            for edge in canvas.edges {
                print("drive=canvas-edge \(edge.id) \(edge.from.node):\(edge.from.side?.rawValue ?? "auto") -> \(edge.to.node):\(edge.to.side?.rawValue ?? "auto") label=\(edge.label ?? "none")")
            }
        default:
            return nil
        }
        return true
    }

    /// A mouse drag between two points of the window, counted from its top left, through the board's handling
    /// as a real drag goes, and to the window for what the board passes on.
    private static func drag(from start: CGPoint, to end: CGPoint, flags: NSEvent.ModifierFlags) {
        guard let board = CanvasInputView.current, let window = board.window else { return }
        let height = window.contentView?.frame.height ?? 0
        let steps: [(NSEvent.EventType, CGPoint)] = [(.leftMouseDown, start)]
            + (1...10).map { (.leftMouseDragged, CGPoint(x: start.x + (end.x - start.x) * Double($0) / 10, y: start.y + (end.y - start.y) * Double($0) / 10)) }
            + [(.leftMouseUp, end)]
        for (type, point) in steps {
            guard let event = NSEvent.mouseEvent(
                with: type, location: NSPoint(x: point.x, y: height - point.y), modifierFlags: flags,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                eventNumber: 0, clickCount: 1, pressure: 1
            ) else { continue }
            if let remaining = board.handle(event) {
                window.sendEvent(remaining)
            }
        }
    }

    /// A grid of text cards, each joined to the next one in its row, to check that a large board stays fast.
    private static func writeStressCanvas(count: Int) async -> Bool {
        guard let vault, let root = vault.root else {
            print("drive=error no vault")
            return false
        }
        let columns = max(Int(Double(count).squareRoot()), 1)
        var nodes: [CanvasNode] = []
        var edges: [CanvasEdge] = []
        for index in 0..<count {
            let (row, column) = index.quotientAndRemainder(dividingBy: columns)
            let color = CanvasColor.Preset(rawValue: index % 7).map(CanvasColor.preset)
            nodes.append(CanvasNode(
                id: "card-\(index)",
                content: .text("## Card \(index)\n\nRow \(row), column \(column). Some **bold** text and a [[Bem-vindo|link]]."),
                x: column * 320, y: row * 220, width: 260, height: 160, color: color
            ))
            if column > 0 {
                edges.append(CanvasEdge(
                    id: "edge-\(index)",
                    from: .init(node: "card-\(index - 1)", side: .right, shape: .none),
                    to: .init(node: "card-\(index)", side: .left, shape: .arrow),
                    label: column % 5 == 0 ? "next" : nil
                ))
            }
        }
        let url = root.appending(path: "Stress.canvas")
        do {
            try CanvasFile(nodes: nodes, edges: edges).text.write(to: url, atomically: true, encoding: .utf8)
        } catch {
            print("drive=error \(error.localizedDescription)")
            return false
        }
        vault.reloadTree()
        guard let item = vault.tree.item(atPath: "Stress.canvas") else {
            print("drive=error stress canvas not in the tree")
            return false
        }
        vault.reveal(item)
        try? await Task.sleep(for: .seconds(1))
        return true
    }
}
#endif
