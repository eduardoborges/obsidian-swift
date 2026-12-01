import SwiftUI
import VaultKit

extension EnvironmentValues {
    /// The find bar's matches in the text of a code block or an HTML block, which shows it as written.
    @Entry var findRanges: [FindRange] = []
    /// The finder's choice the current match is marked for.
    @Entry var findChoice = 0
    /// Scrolls the code block or table that holds the text sideways, to bring the current match into sight.
    @Entry var sidewaysFindScroll: ScrollViewProxy?
}

/// Marks a match of the find bar's query in a `Text`, so `findRings` can find where it's laid out.
nonisolated struct FindMatchMarker: TextAttribute {
    let isCurrent: Bool
}

/// Where the find bar's current match is laid out, for reading view to bring it into sight.
struct CurrentFindMatchKey: PreferenceKey {
    struct Match {
        let bounds: Anchor<CGRect>
        /// The finder's choice the match is marked for.
        let choice: Int
    }

    static let defaultValue: Match? = nil

    static func reduce(value: inout Match?, nextValue: () -> Match?) {
        value = value ?? nextValue()
    }
}

extension Text {
    /// A match's text, marked for `findRings`.
    func findMatch(_ mark: FindMark) -> Text {
        customAttribute(FindMatchMarker(isCurrent: mark == .current))
    }

    /// `string`, with the matches at `ranges`, UTF-16 offsets into its characters, marked for `findRings`.
    init(_ string: AttributedString, marking ranges: [FindRange]) {
        guard !ranges.isEmpty else {
            self.init(string)
            return
        }
        let characters = String(string.characters)
        var pieces: [Text] = []
        var start = string.startIndex
        for found in ranges {
            guard let range = Range(found.range, in: characters) else { continue }
            let lower = AttributedString.Index(range.lowerBound, within: string) ?? start
            let upper = AttributedString.Index(range.upperBound, within: string) ?? lower
            pieces.append(Text(AttributedString(string[start..<lower])))
            pieces.append(Text(AttributedString(string[lower..<upper])).findMatch(found.mark))
            start = upper
        }
        pieces.append(Text(AttributedString(string[start...])))
        self.init(joining: pieces)
    }

    /// The pieces as one `Text`, joined in pairs, then pairs of pairs. Each join nests a level, and joining them one by
    /// one would nest a block with thousands of matches thousands deep, which overflows the stack when it's laid out.
    init(joining pieces: [Text]) {
        var level = pieces
        while level.count > 1 {
            level = stride(from: 0, to: level.count, by: 2).map { index in
                index + 1 < level.count ? Text("\(level[index])\(level[index + 1])") : level[index]
            }
        }
        self = level.first ?? Text(verbatim: "")
    }
}

extension View {
    /// Draws the find bar's matches in the `Text` inside, marked with `findMatch`, as Obsidian's reading view does: a
    /// faint ring around each match, and one in the accent color around the current match, which tells reading view
    /// where it is with `CurrentFindMatchKey`. Nothing changes without `isOn`.
    func findRings(_ isOn: Bool) -> some View {
        modifier(FindRings(isOn: isOn))
    }
}

private struct FindRings: ViewModifier {
    let isOn: Bool
    @Environment(\.findChoice) private var choice
    @Environment(\.sidewaysFindScroll) private var sidewaysScroll

    private static let sideMargin: CGFloat = 64

    private struct Ring {
        let rect: CGRect
        let isCurrent: Bool
    }

    // Always the same modifier, since a branch would give the text a new identity, and an image in it would load again.
    func body(content: Content) -> some View {
        content.overlayPreferenceValue(Text.LayoutKey.self) { layouts in
            if isOn {
                GeometryReader { proxy in
                    let rings = Self.rings(in: layouts, proxy: proxy)
                    ZStack(alignment: .topLeading) {
                        // Around the text, as Obsidian's box shadows are, so the letters stay clear.
                        Path { path in
                            for ring in rings where !ring.isCurrent {
                                path.addRoundedRect(in: ring.rect.insetBy(dx: -1, dy: -1), cornerSize: CGSize(width: 2, height: 2))
                            }
                        }
                        .stroke(Color.primary.opacity(0.3), lineWidth: 2)
                        Path { path in
                            for ring in rings where ring.isCurrent {
                                path.addRoundedRect(in: ring.rect.insetBy(dx: -1.5, dy: -1.5), cornerSize: CGSize(width: 2, height: 2))
                            }
                        }
                        .stroke(Color.accentColor, lineWidth: 3)
                        if let current = rings.filter(\.isCurrent).map(\.rect).reduce(nil, { $0?.union($1) ?? $1 }) {
                            // The id and the bounds go on the match's own frame, before `position` fills the reader. The
                            // margin on either side keeps the ring clear of the edge, and of a code block's language,
                            // when it scrolls there.
                            Color.clear
                                .frame(width: current.width + 2 * Self.sideMargin, height: current.height)
                                .id(ReadingFinder.currentMatchInTextID)
                                .anchorPreference(key: CurrentFindMatchKey.self, value: .bounds) { [choice] in
                                    CurrentFindMatchKey.Match(bounds: $0, choice: choice)
                                }
                                // A scroll view finds the id only once it's laid out.
                                .onGeometryChange(for: CGRect.self) { _ in current } action: { _ in scrollSideways() }
                                .position(x: current.midX, y: current.midY)
                                .onAppear(perform: scrollSideways)
                        }
                    }
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
    }

    /// Brings the current match into sight in a code block or table that scrolls sideways, once it's laid out.
    private func scrollSideways() {
        guard let sidewaysScroll else { return }
        Task { sidewaysScroll.scrollTo(ReadingFinder.currentMatchInTextID) }
    }

    /// Each marked run's rect in this view, one per line a match takes.
    private static func rings(in layouts: Text.LayoutKey.Value, proxy: GeometryProxy) -> [Ring] {
        var rings: [Ring] = []
        for anchored in layouts {
            let origin = proxy[anchored.origin]
            for line in anchored.layout {
                for run in line {
                    guard let marker = run[FindMatchMarker.self] else { continue }
                    rings.append(Ring(rect: run.typographicBounds.rect.offsetBy(dx: origin.x, dy: origin.y), isCurrent: marker.isCurrent))
                }
            }
        }
        return rings
    }
}
