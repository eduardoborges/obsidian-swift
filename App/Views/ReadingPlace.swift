import SwiftUI
import VaultKit

/// Where reading view is in its note. It tracks the scroll without redrawing the view, so the history can read the
/// place when the window leaves the note, and it scrolls back to a place on Back and Forward.
@MainActor
final class ReadingPlace: NotePlaceSource {
    /// The scroll view's content, which the blocks' tops are measured in.
    static let space = "ReadingPlace"

    weak var note: NoteSession?
    var strictLineBreaks = false
    /// The top of each of the note's top-level blocks on screen, by index. The ones a folded heading hides aren't.
    var blockTops: [Int: CGFloat] = [:]
    private var geometry: ScrollGeometry?
    /// A place being brought back, which stands for where the view is until it gets there.
    private var restoring: NotePlace?

    var place: NotePlace? {
        if let restoring { return restoring }
        guard let visibleTop, let positions else { return nil }
        return NotePlace(topLine: positions.line(at: visibleTop))
    }

    func scrolled(_ geometry: ScrollGeometry) {
        self.geometry = geometry
    }

    /// Scrolls to `place` once the blocks are laid out. For a second and a half after, images above it can load and
    /// grow, so it scrolls back each time, until the view scrolls some other way.
    func restore(_ place: NotePlace, scroll: @escaping (CGFloat) -> Void) {
        restoring = place
        Task {
            defer { restoring = nil }
            // A note that has just opened gets its blocks' frames a few turns later.
            for _ in 0..<20 where positions == nil {
                try? await Task.sleep(for: .milliseconds(50))
            }
            var settled: CGFloat?
            for _ in 0..<16 {
                guard let now = visibleTop, let target = reachableTop(for: place) else { return }
                if let settled, abs(now - settled) > 0.5 { return }
                if abs(target - now) > 0.5 {
                    scroll(target)
                }
                try? await Task.sleep(for: .milliseconds(100))
                settled = visibleTop
                restoring = nil
            }
        }
    }

    /// The content's y at the top of what shows, below the toolbar.
    private var visibleTop: CGFloat? {
        geometry.map { $0.contentOffset.y + $0.contentInsets.top }
    }

    /// Where `place` is, as far as the view can scroll: near the end of a note, the last line stops at the bottom.
    private func reachableTop(for place: NotePlace) -> CGFloat? {
        guard let geometry, let positions else { return nil }
        let insets = geometry.contentInsets
        let lowest = geometry.contentSize.height + insets.bottom - geometry.visibleRect.height + insets.top
        return min(max(positions.y(at: place.topLine), 0), max(lowest, 0))
    }

    /// Where the blocks on screen start, or nil before they're laid out.
    private var positions: LinePositions? {
        guard let note, let geometry, !blockTops.isEmpty else { return nil }
        let text = note.text
        let lines = ReadingModel.blocksWithLines(for: text, strictLineBreaks: strictLineBreaks).lines
        let starts = blockTops.filter { lines.indices.contains($0.key) }.sorted { $0.key < $1.key }
            .map { LinePositions.Start(line: lines[$0.key], y: $0.value) }
        let end = LinePositions.Start(line: NoteLines.count(in: text as NSString), y: geometry.contentSize.height)
        return LinePositions(starts: starts, end: end)
    }
}

extension View {
    /// Keeps the top of the block at `index` in `place`, for a note's own blocks in reading view.
    @ViewBuilder
    func reportsTop(ofBlock index: Int, to place: ReadingPlace?) -> some View {
        if let place {
            onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(ReadingPlace.space)).minY } action: { top in
                place.blockTops[index] = top
            }
            .onDisappear { place.blockTops[index] = nil }
        } else {
            self
        }
    }
}
