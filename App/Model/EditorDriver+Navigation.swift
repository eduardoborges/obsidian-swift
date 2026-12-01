#if DEBUG
import AppKit
import VaultKit

extension EditorDriver {
    /// Steps for links and the history, in either view. `follow=TEXT` clicks the first link that shows `TEXT`: in
    /// the visual editor through the text view, as a click does, and otherwise through `VaultModel.follow`, as
    /// reading view's links do. `followlink` runs Go › Follow Link on the editor's caret, as after `after=TEXT`.
    /// `back` and `forward` run Go › Back and Forward. Each prints
    /// `drive=at PATH#SUBPATH back=N forward=N` once the window settles. `top` prints the line at the top of the
    /// editor, below the toolbar, to check where a link scrolled.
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
        case "back":
            vault.goBack()
        case "forward":
            vault.goForward()
        case "top":
            printTopLine()
            return true
        default:
            return false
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

    private static func printTopLine() {
        guard let textView, let window = textView.window, let layout = textView.layoutManager,
              let container = textView.textContainer, let scrollView = textView.enclosingScrollView else {
            print("drive=top no editor")
            return
        }
        let clip = scrollView.contentView
        let underToolbar = max(0, clip.convert(clip.bounds, to: nil).maxY - window.contentLayoutRect.maxY)
        let point = NSPoint(x: 0, y: clip.bounds.minY + underToolbar + 12 - textView.textContainerOrigin.y)
        let character = layout.characterIndexForGlyph(at: layout.glyphIndex(for: point, in: container))
        let text = textView.string as NSString
        let line = text.substring(with: text.lineRange(for: NSRange(location: min(character, text.length), length: 0)))
        print("drive=top \(line.trimmingCharacters(in: .newlines))")
    }
}
#endif
