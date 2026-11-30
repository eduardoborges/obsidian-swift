import SwiftUI
import VaultKit

extension EnvironmentValues {
    /// The note's folds, for the blocks of reading view that start on a line that folds. Nil where nothing folds, as
    /// in an embed or a canvas card.
    @Entry var readingFolds: ReadingFolds?
}

/// What folds in the note reading view shows, by the zero-based line each fold starts on, as the editor has them.
struct ReadingFolds {
    /// The kind of fold that starts on each line that can fold.
    let foldable: [Int: FoldRanges.Fold.Kind]
    let folded: Set<Int>
    /// Where the chevrons note whether they're on screen.
    let onScreen: FoldLinesOnScreen
    let toggle: (Int) -> Void

    func canFold(_ line: Int?) -> Bool {
        line.map { foldable[$0] != nil } ?? false
    }

    func isFolded(_ line: Int?) -> Bool {
        line.map { folded.contains($0) } ?? false
    }
}

/// The lines of reading view whose fold chevrons are on screen, for View › Toggle Fold, which acts on the first of
/// them in place of a caret. Nothing draws from it, so it isn't observed.
final class FoldLinesOnScreen {
    private(set) var lines: Set<Int> = []

    func update(_ line: Int, isOnScreen: Bool) {
        if isOnScreen {
            lines.insert(line)
        } else {
            lines.remove(line)
        }
    }
}

extension View {
    /// A heading or list item that folds: a chevron in the margin on its left, shown while the pointer is over it,
    /// while it has the keyboard focus or while it's folded, and an ellipsis after it while it's folded. Either one
    /// unfolds it.
    func foldable(line: Int?, title: String) -> some View {
        modifier(FoldableRow(line: line, title: title))
    }
}

private struct FoldableRow: ViewModifier {
    let line: Int?
    let title: String
    @Environment(\.readingFolds) private var folds
    @State private var isHovering = false
    @FocusState private var isChevronFocused: Bool

    func body(content: Content) -> some View {
        if let folds, folds.canFold(line), let line {
            let isFolded = folds.isFolded(line)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                FoldChevron(line: line, isFolded: isFolded, title: title) { folds.toggle(line) }
                    .focused($isChevronFocused)
                    .opacity(isHovering || isFolded || isChevronFocused ? 1 : 0)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    content
                    if isFolded {
                        FoldEllipsis { folds.toggle(line) }
                    }
                }
            }
            .onHover { isHovering = $0 }
            // The chevron sits in the margin, so the text lines up with the blocks around it.
            .padding(.leading, -(FoldChevron.width + 6))
        } else {
            content
        }
    }
}

/// The chevron that folds or unfolds a heading, list item or callout.
struct FoldChevron: View {
    static let width: CGFloat = 16

    let line: Int
    let isFolded: Bool
    let title: String
    let toggle: () -> Void
    @Environment(\.readingFolds) private var folds
    @State private var isOnScreen = false

    var body: some View {
        Button(action: toggle) {
            Image(systemName: isFolded ? "chevron.right" : "chevron.down")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: Self.width, height: Self.width)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(isFolded ? "Unfold" : "Fold")
        .accessibilityLabel(isFolded ? "Unfold \(title)" : "Fold \(title)")
        .onScrollVisibilityChange(threshold: 0.5) { isOnScreen in
            self.isOnScreen = isOnScreen
            folds?.onScreen.update(line, isOnScreen: isOnScreen)
        }
        // An edit above the line, like a property added, moves it.
        .onChange(of: line) { old, new in
            guard isOnScreen else { return }
            folds?.onScreen.update(old, isOnScreen: false)
            folds?.onScreen.update(new, isOnScreen: true)
        }
        // As when a fold around it hides it.
        .onDisappear {
            folds?.onScreen.update(line, isOnScreen: false)
        }
    }
}

/// The ellipsis after a folded heading or list item, which unfolds it.
struct FoldEllipsis: View {
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            Text("…")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 1)
                .background(.quaternary, in: .capsule)
        }
        .buttonStyle(.plain)
        .help("Show the folded lines")
        // The chevron on the same line does the same thing, and VoiceOver would read it twice.
        .accessibilityHidden(true)
    }
}
