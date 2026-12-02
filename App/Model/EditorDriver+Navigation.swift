#if DEBUG
import AppKit
import VaultKit

extension EditorDriver {
    /// Steps for links and the history, in either view. `follow=TEXT` clicks the first link that shows `TEXT`: in
    /// the visual editor through the text view, as a click does, and otherwise through `VaultModel.follow`, as
    /// reading view's links do. `followlink` runs Go › Follow Link on the editor's caret, as after `after=TEXT`.
    /// `back` and `forward` run Go › Back and Forward. `clicktext=TEXT` clicks the middle of the first `TEXT` in the
    /// editor, pressing and releasing the mouse through the text view as a real click does, with modifiers held as in
    /// `clicktext=cmd+TEXT` (`shift`, `opt`, `ctrl`, `cmd`). Each of these prints `drive=at PATH#SUBPATH back=N
    /// forward=N` once the window settles, and `at` prints the same line on its own. `back=quick` goes straight on
    /// instead, as a second press right after the first does. `top` prints the line at the top of the editor, below
    /// the toolbar, to check where a link scrolled.
    ///
    /// `wheel=DY` scrolls the note DY points down (up when negative), as a trackpad does, in either editor or reading
    /// view. `place` prints the place the history would keep: the line at the top with the fraction scrolled past,
    /// that line's text, and the selection as `LINE:COLUMN-LINE:COLUMN`. After Back and Forward, `place` and `scroll`
    /// should print what they printed before the window left the note.
    /// `mode=editing`, `mode=source` and `mode=reading` switch the view, as ⌘E and the Live Preview setting do.
    static func driveNavigation(_ command: String, _ argument: String) async -> Bool {
        guard let vault else {
            print("drive=error no vault")
            return false
        }
        switch command {
        case "follow":
            guard follow(argument, in: vault) else { return false }
        case "followlink":
            guard let textView else {
                print("drive=error no editor")
                return false
            }
            textView.followLinkAtCaret(nil)
        case "clicktext":
            guard clickText(argument) else { return false }
        case "back":
            vault.goBack()
        case "forward":
            vault.goForward()
        case "top":
            printTopLine()
            return true
        case "at":
            break
        case "wheel":
            return await wheel(argument)
        case "place":
            printPlace(of: vault)
            return true
        case "mode":
            guard ["editing", "source", "reading"].contains(argument) else {
                print("drive=error no mode: \(argument)")
                return false
            }
            if (vault.mode == .reading) != (argument == "reading") {
                vault.toggleMode()
            }
            vault.showsMarkdownSource = argument == "source"
            try? await Task.sleep(for: .milliseconds(500))
            print("drive=mode \(argument)")
            return true
        default:
            return false
        }
        if argument == "quick" {
            return true
        }
        // The next note's view appears, and the anchor scrolls, a few turns of the main queue later.
        try? await Task.sleep(for: .milliseconds(800))
        let anchor = vault.history.current?.subpath.map { "#" + $0.displayText } ?? ""
        print("drive=at \(vault.selection ?? "none")\(anchor) back=\(vault.history.back.count) forward=\(vault.history.forward.count)")
        return true
    }

    private static func follow(_ text: String, in vault: VaultModel) -> Bool {
        if let textView, textView.window != nil, vault.mode == .editing, !vault.showsMarkdownSource {
            let found = (textView.string as NSString).range(of: text)
            guard found.location != NSNotFound,
                  let link = textView.textStorage?.attribute(.link, at: found.location, effectiveRange: nil) else {
                print("drive=error no link on: \(text)")
                return false
            }
            textView.clicked(onLink: link, at: found.location)
            return true
        }

        guard let note = vault.openNote else {
            print("drive=error no note")
            return false
        }
        let found = (note.text as NSString).range(of: text)
        let link = LivePreview.analyze(note.text).links.first { NSIntersectionRange($0.range, found).length > 0 }
        let noteLink: NoteLink? = switch link?.target {
        case .wiki(let wikiLink): .wiki(wikiLink)
        case .markdown(let destination): NoteLink.url(forMarkdownDestination: destination).flatMap(NoteLink.init(url:))
        case .footnote, nil: nil
        }
        guard found.location != NSNotFound, let noteLink else {
            print("drive=error no link on: \(text)")
            return false
        }
        vault.follow(noteLink, from: note.item.path)
        return true
    }

    private static func clickText(_ argument: String) -> Bool {
        let (modifiers, text) = heldModifiers(argument)
        guard let textView, let window = textView.window, let layout = textView.layoutManager, let container = textView.textContainer else {
            print("drive=error no editor")
            return false
        }
        let found = (textView.string as NSString).range(of: text)
        guard found.location != NSNotFound else {
            print("drive=error not found: \(text)")
            return false
        }
        layout.ensureLayout(for: container)
        let glyphs = layout.glyphRange(forCharacterRange: found, actualCharacterRange: nil)
        let rect = layout.boundingRect(forGlyphRange: glyphs, in: container)
        let origin = textView.textContainerOrigin
        let point = textView.convert(NSPoint(x: rect.midX + origin.x, y: rect.midY + origin.y), to: nil)
        guard let press = mouseEvent(.leftMouseDown, at: point, modifiers: modifiers, in: window),
              let release = mouseEvent(.leftMouseUp, at: point, modifiers: modifiers, in: window) else { return false }
        // The text view tracks the mouse itself and reads the release from the queue, so the release goes there
        // first. The window is never key here, so the press goes straight to the text view, as in `drag`.
        NSApp.postEvent(release, atStart: false)
        window.makeFirstResponder(textView)
        textView.mouseDown(with: press)
        print("drive=clicktext \(argument) selection=\(textView.selectedRange())")
        return true
    }

    /// Splits `cmd+opt+TEXT` into the modifiers it names and the text after them.
    static func heldModifiers(_ argument: String) -> (NSEvent.ModifierFlags, String) {
        let names: [String: NSEvent.ModifierFlags] = ["shift": .shift, "opt": .option, "ctrl": .control, "cmd": .command]
        var modifiers: NSEvent.ModifierFlags = []
        var rest = Substring(argument)
        while let plus = rest.firstIndex(of: "+"), let flag = names[String(rest[..<plus])] {
            modifiers.insert(flag)
            rest = rest[rest.index(after: plus)...]
        }
        return (modifiers, String(rest))
    }

    static func mouseEvent(_ type: NSEvent.EventType, at point: NSPoint, modifiers: NSEvent.ModifierFlags, in window: NSWindow) -> NSEvent? {
        NSEvent.mouseEvent(
            with: type, location: point, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        )
    }

    private static func wheel(_ argument: String) async -> Bool {
        // The note's scroll view is the widest one with more to show. The sidebar's list is narrower.
        func scrollViews(in view: NSView) -> [NSScrollView] {
            ((view as? NSScrollView).map { [$0] } ?? []) + view.subviews.flatMap(scrollViews)
        }
        let window = NSApp.windows.first(where: \.isVisible)
        let scrollView = (window?.contentView).map(scrollViews)?
            .filter { ($0.documentView?.frame.height ?? 0) > $0.contentView.bounds.height + 1 }
            .max { $0.frame.width < $1.frame.width }
        guard let delta = Int32(argument), let scrollView,
              let made = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -delta, wheel2: 0, wheel3: 0),
              let event = NSEvent(cgEvent: made) else {
            print("drive=error no wheel: \(argument)")
            return false
        }
        // A scroll made in code belongs to no window, so it goes to the scroll view itself.
        scrollView.scrollWheel(with: event)
        try? await Task.sleep(for: .milliseconds(300))
        print("drive=wheel \(type(of: scrollView)) y=\(Int(scrollView.contentView.bounds.minY))")
        return true
    }

    private static func printPlace(of vault: VaultModel) {
        guard let note = vault.openNote, let place = note.placeSource?.place else {
            print("drive=place none")
            return
        }
        let text = note.text as NSString
        let line = NoteLines.location(ofLine: Int(place.topLine), in: text)
            .map { text.substring(with: text.lineRange(for: NSRange(location: $0, length: 0))) } ?? ""
        let selection = place.selection.map { "\($0.from.line):\($0.from.column)-\($0.to.line):\($0.to.column)" } ?? "none"
        print("drive=place top=\(String(format: "%.2f", place.topLine)) line=\(line.trimmingCharacters(in: .whitespacesAndNewlines)) selection=\(selection)")
    }

    private static func printTopLine() {
        guard let textView, textView.window != nil, let layout = textView.layoutManager,
              let container = textView.textContainer, let scrollView = textView.enclosingScrollView else {
            print("drive=top no editor")
            return
        }
        let clip = scrollView.contentView
        let top = clip.convert(NSPoint(x: 0, y: clip.bounds.minY + clip.contentInsets.top + 12), to: textView)
        let point = NSPoint(x: 0, y: top.y - textView.textContainerOrigin.y)
        let character = layout.characterIndexForGlyph(at: layout.glyphIndex(for: point, in: container))
        let text = textView.string as NSString
        let line = text.substring(with: text.lineRange(for: NSRange(location: min(character, text.length), length: 0)))
        print("drive=top \(line.trimmingCharacters(in: .newlines))")
    }
}
#endif
