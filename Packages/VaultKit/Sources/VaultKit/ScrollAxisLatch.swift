import Foundation

/// Whether a scroll over something that scrolls only sideways, like a wide table in a note, moves it or the note
/// around it. A trackpad swipe goes sideways when it starts more sideways than up or down, and keeps that direction
/// through its momentum, so a swipe that drifts doesn't hand over halfway. A mouse wheel decides at each step. With
/// nothing to scroll sideways, everything goes to the note.
///
/// Only the events that follow a swipe's own start, in order, keep its direction. Any other event of a swipe, as from
/// one that started somewhere else, goes to the note.
public struct ScrollAxisLatch: Sendable {
    /// Where an event falls in a scroll.
    public enum Step: Sendable {
        /// The first event of a trackpad swipe.
        case gestureStart
        case gestureChanged
        /// The fingers left the trackpad. Momentum may follow.
        case gestureEnded
        case momentumStart
        case momentumChanged
        case momentumEnded
        /// Fingers rest on the trackpad before a swipe, or to stop one's momentum.
        case touch
        /// A mouse wheel's step, which belongs to no swipe.
        case wheel
    }

    private var sideways = false
    private var last: Step?

    public init() {}

    public mutating func scrollsSideways(_ step: Step, deltaX: CGFloat, deltaY: CGFloat, canScrollSideways: Bool) -> Bool {
        switch step {
        case .touch:
            return false
        case .gestureStart, .wheel:
            sideways = canScrollSideways && abs(deltaX) > abs(deltaY)
        case .gestureChanged, .gestureEnded, .momentumStart, .momentumChanged, .momentumEnded:
            if !Self.continues(last, with: step) {
                sideways = false
            }
        }
        last = step
        return sideways
    }

    /// Whether `step` comes right after `previous` in one swipe.
    private static func continues(_ previous: Step?, with step: Step) -> Bool {
        switch (previous, step) {
        case (.gestureStart?, .gestureChanged), (.gestureChanged?, .gestureChanged),
             (.gestureStart?, .gestureEnded), (.gestureChanged?, .gestureEnded),
             (.gestureEnded?, .momentumStart),
             (.momentumStart?, .momentumChanged), (.momentumChanged?, .momentumChanged),
             (.momentumStart?, .momentumEnded), (.momentumChanged?, .momentumEnded):
            true
        default:
            false
        }
    }
}
