#if DEBUG
import AppKit
import VaultKit

extension EditorDriver {
    static let paneSteps: Set<String> = ["pane", "outline", "outlinego", "outlinemove", "outlinestep", "outgoing", "outgoinglink", "tags", "tagsearch", "allprops", "allpropsearch", "preview", "previewclose"]

    /// Steps for the inspector's panes. `pane=NAME` opens the inspector on an `InspectorPane` (`outline`, `tags`…) and
    /// prints what VoiceOver reads for each segment of the pane picker.
    /// `outline` prints the open note's headings, indented two spaces a level, with `*` on the one the editor's caret
    /// is under. `outlinego=TEXT` scrolls to the first heading with that text, as picking it does (follow with `top`).
    /// `outlinemove=FROM>TO` drags heading FROM before heading TO, both counted from 0, and `outlinestep=TEXT>up` (or
    /// `>down`) runs Move Section Up or Down on a heading. The moves print the outline and the next Undo.
    /// `outgoing` prints the Outgoing links pane's sections, and `outgoinglink=NAME` presses Link on the first unlinked
    /// mention of the note called NAME, then prints the line and the next Undo. `tags` prints the Tags pane's tree,
    /// with `tags=name`, `tags=frequency` or `tags=flat` for its options, and `allprops` (or `allprops=name`) prints
    /// All properties. `tagsearch=TAG` and `allpropsearch=NAME` click a row and print the search it fills in.
    /// In the editor, `preview=TEXT` rests the pointer on the first link whose text holds TEXT with ⌘ down, the way a
    /// person does, and prints the note and subpath the popover shows, and `previewclose` moves the pointer off the
    /// text and prints whether the popover closed.
    static func drivePanes(_ command: String, _ argument: String) async -> Bool {
        guard let vault else {
            print("drive=error no vault")
            return false
        }
        switch command {
        case "pane":
            guard let pane = InspectorPane(rawValue: argument) else {
                print("drive=error no pane: \(argument)")
                return false
            }
            vault.show(pane)
            try? await Task.sleep(for: .milliseconds(300))
            print("drive=pane \(vault.inspectorPane.rawValue) shown=\(vault.isShowingBacklinks) segments=\(paneSegmentNames().joined(separator: ", "))")
            return true
        case "tags":
            let nodes = await vault.index.tagNodes(nested: argument != "flat", order: argument == "name" ? .name : .frequency)
            func lines(_ nodes: [TagNode], depth: Int) -> [String] {
                nodes.flatMap { [String(repeating: "  ", count: depth) + "\($0.label) \($0.noteCount)"] + lines($0.children ?? [], depth: depth + 1) }
            }
            print("drive=tags \(lines(nodes, depth: 0).joined(separator: " | "))")
            return true
        case "allprops":
            let declared = vault.root.map(PropertyType.declared(inVault:)) ?? [:]
            let usage = await vault.index.propertyUsage(declared: declared, order: argument == "name" ? .name : .frequency)
            print("drive=allprops \(usage.map { "\($0.name) (\($0.type.title)) \($0.noteCount)" }.joined(separator: " | "))")
            return true
        case "tagsearch", "allpropsearch":
            var request: String?
            if command == "tagsearch" {
                vault.search(tag: argument)
                request = vault.searchRequest
            } else {
                let declared = vault.root.map(PropertyType.declared(inVault:)) ?? [:]
                let usage = await vault.index.propertyUsage(declared: declared, order: .name)
                request = usage.first { $0.name == argument }?.searchQuery
                vault.searchRequest = request
            }
            print("drive=search \(request ?? "none")")
            try? await Task.sleep(for: .milliseconds(500))
            return true
        case "preview", "previewclose":
            return await drivePreview(command, argument)
        default:
            break
        }

        guard let note = vault.openNote else {
            print("drive=error no note")
            return false
        }
        let outline = OutlineSnapshot(text: note.text, headings: NoteOutline.headings(in: note.text))
        switch command {
        case "outline":
            printOutline(of: note)
        case "outlinego":
            guard let heading = outline.headings.first(where: { $0.text == argument }) else {
                print("drive=error no heading: \(argument)")
                return false
            }
            vault.show(heading, takingFocus: true)
            try? await Task.sleep(for: .milliseconds(600))
            print("drive=outlinego \(heading.path.joined(separator: " › ")) line=\(heading.line)")
        case "outlinemove", "outlinestep":
            let parts = argument.split(separator: ">", maxSplits: 1).map(String.init)
            guard parts.count == 2 else {
                print("drive=error bad move: \(argument)")
                return false
            }
            let from: Int
            let to: Int
            if command == "outlinemove", let index = Int(parts[0]), let destination = Int(parts[1]) {
                (from, to) = (index, destination)
            } else if let index = outline.headings.firstIndex(where: { $0.text == parts[0] }),
                      let destination = NoteOutline.destination(movingSectionOf: index, up: parts[1] == "up", in: outline.headings) {
                (from, to) = (index, destination)
            } else {
                print("drive=error can't move: \(argument)")
                return false
            }
            let undoManager = textView?.window != nil ? textView?.undoManager : NSApp.windows.first(where: \.isVisible)?.undoManager
            vault.moveSection(from, before: to, in: outline, undoManager: undoManager)
            try? await Task.sleep(for: .milliseconds(300))
            printOutline(of: note)
            print("drive=undo \(undoManager?.canUndo == true ? undoManager?.undoActionName ?? "" : "none")")
        case "outgoing":
            let links = OutgoingLink.links(in: note.text, at: note.item.path, resolver: vault.resolver)
            let unlinked = UnlinkedMentions.find(in: note.text, at: note.item.path, candidates: await vault.unlinkedMentionCandidates())
            let resolved = links.compactMap { $0.file?.name }
            let unresolved = links.filter { $0.file == nil }.map(\.target)
            print("drive=outgoing links=\(resolved.joined(separator: ", ")) unresolved=\(unresolved.joined(separator: ", "))")
            print("drive=outgoing unlinked=\(unlinked.map { "\($0.note.path): \($0.mentions.map(\.text).joined(separator: ", "))" }.joined(separator: " | "))")
        case "outgoinglink":
            let unlinked = UnlinkedMentions.find(in: note.text, at: note.item.path, candidates: await vault.unlinkedMentionCandidates())
            guard let group = unlinked.first(where: { $0.note.name == argument }), let mention = group.mentions.first else {
                print("drive=error no unlinked mention of: \(argument)")
                return false
            }
            let undoManager = textView?.window != nil ? textView?.undoManager : NSApp.windows.first(where: \.isVisible)?.undoManager
            vault.link(mention, in: note, to: group.note, undoManager: undoManager)
            try? await Task.sleep(for: .milliseconds(300))
            let text = note.text as NSString
            let line = text.substring(with: text.lineRange(for: NSRange(location: mention.range.location, length: 0)))
            print("drive=outgoinglink \(line.trimmingCharacters(in: .newlines)) undo=\(undoManager?.canUndo == true ? undoManager?.undoActionName ?? "" : "none")")
        default:
            return false
        }
        return true
    }

    /// Goes through the text view's own pointer hook, so the link lookup, the delays and the popover all run.
    private static func drivePreview(_ command: String, _ argument: String) async -> Bool {
        guard let textView, let pagePreview, let storage = textView.textStorage else {
            print("drive=error no editor")
            return false
        }
        if command == "previewclose" {
            textView.onPointerMove?(nil, [])
            try? await Task.sleep(for: PagePreviewHover<EditorPagePreview.HoveredLink>.closeDelay + .milliseconds(200))
            print("drive=preview closed=\(pagePreview.shownTarget == nil)")
            return true
        }
        var found: NSRange?
        storage.enumerateAttribute(.link, in: NSRange(location: 0, length: storage.length)) { value, range, stop in
            if value != nil, (storage.string as NSString).substring(with: range).contains(argument) {
                found = range
                stop.pointee = true
            }
        }
        guard let found, let layout = textView.layoutManager, let container = textView.textContainer else {
            print("drive=error no link: \(argument)")
            return false
        }
        textView.scrollRangeToVisible(found)
        // The link's `[[` can be hidden and take no width, so aim at the first line of text it shows.
        var shown: NSRect?
        layout.enumerateEnclosingRects(
            forGlyphRange: layout.glyphRange(forCharacterRange: found, actualCharacterRange: nil),
            withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0), in: container
        ) { rect, stop in
            if rect.width > 0 {
                shown = rect
                stop.pointee = true
            }
        }
        guard let rect = shown else {
            print("drive=error link not shown: \(argument)")
            return false
        }
        let origin = textView.textContainerOrigin
        textView.onPointerMove?(NSPoint(x: rect.midX + origin.x, y: rect.midY + origin.y), .command)
        try? await Task.sleep(for: PagePreviewHover<EditorPagePreview.HoveredLink>.openDelay + .milliseconds(400))
        if let target = pagePreview.shownTarget {
            print("drive=preview \(target.item.path) subpath=\(target.subpath.map { "\($0)" } ?? "none")")
        } else {
            print("drive=preview none")
        }
        return true
    }

    /// The accessibility description of each segment in the inspector's pane picker.
    private static func paneSegmentNames() -> [String] {
        func picker(in view: NSView) -> NSSegmentedControl? {
            if let control = view as? NSSegmentedControl, control.segmentCount == InspectorPane.allCases.count {
                return control
            }
            return view.subviews.lazy.compactMap(picker(in:)).first
        }
        guard let control = NSApp.windows.lazy.compactMap({ $0.contentView.flatMap(picker(in:)) }).first else { return [] }
        return (0..<control.segmentCount).map { control.image(forSegment: $0)?.accessibilityDescription ?? "none" }
    }

    private static func printOutline(of note: NoteSession) {
        let headings = NoteOutline.headings(in: note.text)
        let caret = textView.flatMap { $0.window == nil ? nil : $0.selectedRange().location }
        let current = caret.flatMap { NoteOutline.headingIndex(at: $0, in: headings) }
        let lines = headings.enumerated().map { index, heading in
            (index == current ? "*" : "") + String(repeating: "  ", count: heading.depth) + heading.text
        }
        print("drive=outline \(lines.joined(separator: " | "))")
    }
}
#endif
