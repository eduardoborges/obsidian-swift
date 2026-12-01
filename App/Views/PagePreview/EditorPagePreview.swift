import AppKit
import SwiftUI
import VaultKit

/// Obsidian's page preview in the editor: with ⌘ held and the pointer resting on a link, the linked note shows in a
/// popover under it. Moving off both the link and the popover closes it after a moment, which leaves time to move
/// into the popover. Escape, a click in the text, typing and scrolling close it at once.
final class EditorPagePreview: NSObject, NSPopoverDelegate {
    /// A link in the editor, by where its text is, so two links to the same note are two previews.
    nonisolated struct HoveredLink: Equatable, Sendable {
        let link: NoteLink
        let range: NSRange
    }

    /// The resolver, the note the editor shows and the vault, read when they're needed since they change.
    var context: () -> BlockContext? = { nil }
    /// Follows a link the way a click on it in the editor does.
    var onFollow: (NoteLink) -> Void = { _ in }
    private weak var textView: LiveTextView?
    private var hover = PagePreviewHover<HoveredLink>()
    private var waiting: Task<Void, Never>?
    private var popover: NSPopover?
    private var pointer: NSPoint?
    /// What the popover shows, for the editor driver.
    private(set) var shownTarget: PagePreviewTarget?

    func attach(_ textView: LiveTextView) {
        self.textView = textView
        textView.onPointerMove = { [weak self] point, modifiers in
            self?.pointerMoved(to: point, commandHeld: modifiers.contains(.command))
        }
        textView.onPointerInterrupt = { [weak self] in
            self?.close()
        }
    }

    /// `point` is in the text view, or nil once the pointer leaves it.
    func pointerMoved(to point: NSPoint?, commandHeld: Bool) {
        pointer = point
        // Looking up the link under the pointer only matters while ⌘ is down or a preview is up.
        let link = commandHeld || hover.shown != nil ? point.flatMap(link(at:)) : nil
        let target = link.flatMap { commandHeld || $0 == hover.shown ? $0 : nil }
        react(to: hover.pointerMoved(onto: target))
    }

    /// Returns whether a preview was open.
    @discardableResult
    func close() -> Bool {
        waiting?.cancel()
        waiting = nil
        hover.close()
        shownTarget = nil
        guard let popover else { return false }
        self.popover = nil
        popover.close()
        return true
    }

    func popoverDidClose(_ notification: Notification) {
        // Closed by a click elsewhere in the window, or by Escape while it had the keyboard.
        guard let closed = notification.object as? NSPopover, closed === popover else { return }
        popover = nil
        close()
    }

    private func react(to wait: PagePreviewHover<HoveredLink>.Wait) {
        switch wait {
        case .nothing:
            return
        case .open:
            waiting?.cancel()
            waiting = Task { [weak self] in
                try? await Task.sleep(for: PagePreviewHover<HoveredLink>.openDelay)
                guard !Task.isCancelled, let self, let link = self.hover.openDelayEnded() else { return }
                self.show(link)
            }
        case .close:
            waiting?.cancel()
            waiting = Task { [weak self] in
                try? await Task.sleep(for: PagePreviewHover<HoveredLink>.closeDelay)
                guard !Task.isCancelled, let self, self.hover.closeDelayEnded() else { return }
                self.close()
            }
        }
    }

    private func show(_ hovered: HoveredLink) {
        guard let textView, textView.window != nil, let context = context(), let vault = context.vault,
              let target = PagePreviewTarget(hovered.link, from: context.notePath, resolver: context.resolver) else {
            hover.close()
            return
        }
        let rects = rects(for: hovered.range)
        // The line the pointer is on, for a link that wraps.
        guard let anchor = pointer.flatMap({ point in rects.first { $0.contains(point) } }) ?? rects.first else {
            hover.close()
            return
        }

        let preview = PagePreviewView(
            target: target,
            vault: vault,
            onOpen: { [weak self] in
                self?.close()
                self?.onFollow(hovered.link)
            },
            onFollow: { [weak self] link in
                self?.close()
                vault.follow(link, from: target.item.path)
            },
            onPointerInside: { [weak self] isInside in
                guard let self else { return }
                self.react(to: self.hover.pointerInPreview(isInside))
            }
        )
        // The popover is outside the window's SwiftUI tree, so it gets the editor's font size through its root.
        let typography = (textView.layoutManager as? LiveLayoutManager)?.typography ?? Typography()
        let host = NSHostingController(rootView: preview.environment(\.typography, typography))
        host.sizingOptions = NSHostingSizingOptions.preferredContentSize

        if let old = popover {
            popover = nil
            old.close()
        }
        let popover = NSPopover()
        popover.contentViewController = host
        popover.behavior = .semitransient
        popover.delegate = self
        self.popover = popover
        shownTarget = target
        // The text view is flipped, so the rect's bottom edge is maxY.
        popover.show(relativeTo: anchor, of: textView, preferredEdge: .maxY)
    }

    /// The link under `point` that has a note to preview. The point has to be on the link's text, not just past
    /// the end of its line, where the nearest character would be the link's last.
    private func link(at point: NSPoint) -> HoveredLink? {
        guard let textView, let storage = textView.textStorage, storage.length > 0,
              let layout = textView.layoutManager, let container = textView.textContainer,
              let context = context(), context.vault?.showsPagePreviews == true else { return nil }
        let origin = textView.textContainerOrigin
        let glyph = layout.glyphIndex(for: NSPoint(x: point.x - origin.x, y: point.y - origin.y), in: container)
        let index = layout.characterIndexForGlyph(at: glyph)
        guard index < storage.length else { return nil }
        var range = NSRange()
        guard let url = storage.attribute(.link, at: index, longestEffectiveRange: &range, in: NSRange(location: 0, length: storage.length)) as? URL,
              let link = NoteLink(url: url),
              PagePreviewTarget(link, from: context.notePath, resolver: context.resolver) != nil,
              rects(for: range).contains(where: { $0.contains(point) }) else { return nil }
        return HoveredLink(link: link, range: range)
    }

    /// The link's text on each line it takes, in the text view.
    private func rects(for range: NSRange) -> [NSRect] {
        guard let textView, let layout = textView.layoutManager, let container = textView.textContainer else { return [] }
        let glyphs = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        var rects: [NSRect] = []
        layout.enumerateEnclosingRects(
            forGlyphRange: glyphs, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0), in: container
        ) { rect, _ in
            if rect.width > 0 { rects.append(rect) }
        }
        let origin = textView.textContainerOrigin
        return rects.map { $0.offsetBy(dx: origin.x, dy: origin.y) }
    }
}
