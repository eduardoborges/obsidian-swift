import Foundation

/// When a link's page preview opens and closes as the pointer moves, apart from any view. The preview opens once
/// the pointer has rested on a link for `openDelay`, and closes once it has been off both the link and the preview
/// for `closeDelay`, which leaves time to move from the link into the preview and click it.
///
/// Each event returns what to wait for. The caller waits, then reports the wait's end, which decides with what
/// happened in the meantime.
public struct PagePreviewHover<Target: Equatable & Sendable>: Equatable, Sendable {
    public enum Wait: Equatable, Sendable {
        case nothing
        /// Then call `openDelayEnded()`.
        case open
        /// Then call `closeDelayEnded()`.
        case close
    }

    /// Obsidian doesn't document its delays. These are about how its preview feels.
    public static var openDelay: Duration { .milliseconds(350) }
    public static var closeDelay: Duration { .milliseconds(300) }

    /// The target the preview shows.
    public private(set) var shown: Target?
    /// The target the pointer rests on, waiting to show.
    public private(set) var pending: Target?
    private var isOnShownLink = false
    private var isInPreview = false

    public init() {}

    /// The pointer moved onto a link that has `target`, or off every link with nil.
    public mutating func pointerMoved(onto target: Target?) -> Wait {
        isOnShownLink = target != nil && target == shown
        if isOnShownLink {
            pending = nil
            return .nothing
        }
        pending = target
        if target != nil { return .open }
        return shown != nil && !isInPreview ? .close : .nothing
    }

    /// The pointer moved into the preview, or out of it.
    public mutating func pointerInPreview(_ isInside: Bool) -> Wait {
        isInPreview = isInside
        return isInside || shown == nil || isOnShownLink ? .nothing : .close
    }

    /// Returns the target to show now, if the pointer still rests on one.
    public mutating func openDelayEnded() -> Target? {
        guard let target = pending else { return nil }
        pending = nil
        shown = target
        isOnShownLink = true
        isInPreview = false
        return target
    }

    /// Returns whether to close the preview: only when the pointer is on neither the link nor the preview.
    public mutating func closeDelayEnded() -> Bool {
        guard shown != nil, !isOnShownLink, !isInPreview else { return false }
        close()
        return true
    }

    /// Forgets the preview, as after Escape, a click or a keystroke closed it.
    public mutating func close() {
        shown = nil
        pending = nil
        isOnShownLink = false
        isInPreview = false
    }
}
