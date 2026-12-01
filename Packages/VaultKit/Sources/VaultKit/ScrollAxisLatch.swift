import Foundation

/// Whether a scroll over something that scrolls only sideways, like a wide table in a note, moves it or the note
/// around it. A trackpad swipe goes sideways when it starts more sideways than up or down, and keeps that direction
/// through its momentum, so a swipe that drifts doesn't hand over halfway. A mouse wheel decides at each step. With
/// nothing to scroll sideways, everything goes to the note.
public struct ScrollAxisLatch: Sendable {
    /// Where an event falls in a scroll.
    public enum Step: Sendable {
        /// The first event of a trackpad swipe.
        case gestureStart
        /// The rest of a swipe, its momentum included.
        case gestureContinues
        /// A mouse wheel's step, which belongs to no swipe.
        case wheel
    }

    private var sideways = false

    public init() {}

    public mutating func scrollsSideways(_ step: Step, deltaX: CGFloat, deltaY: CGFloat, canScrollSideways: Bool) -> Bool {
        switch step {
        case .gestureStart, .wheel:
            sideways = canScrollSideways && abs(deltaX) > abs(deltaY)
        case .gestureContinues:
            break
        }
        return sideways
    }
}
