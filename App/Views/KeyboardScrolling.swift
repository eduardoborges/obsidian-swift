import AppKit
import SwiftUI

extension View {
    /// Lets the arrow keys, Page Up, Page Down, Space, Home and End scroll this scroll view while it has the
    /// keyboard. A SwiftUI scroll view doesn't do that on its own. The view takes the keyboard when it appears
    /// while `vault.pendingFocus` names `path`, as after the quick switcher opens the file. `scroller` lets code
    /// outside the views scroll it too.
    func scrollsWithKeyboard(takingFocusFor path: String, in vault: VaultModel, scroller: Scroller? = nil) -> some View {
        modifier(KeyboardScrolling(path: path, vault: vault, scroller: scroller))
    }
}

/// Scrolls a scroll view that `scrollsWithKeyboard` manages, as reading view does on Back. The scroll position stays
/// in the modifier, so scrolling doesn't redraw the view that owns the scroll view.
@MainActor
final class Scroller {
    fileprivate var scrollToY: ((CGFloat) -> Void)?

    /// Puts the content's `y` at the top of what shows, below the toolbar.
    func scroll(toY y: CGFloat) {
        scrollToY?(y)
    }
}

private struct KeyboardScrolling: ViewModifier {
    let path: String
    let vault: VaultModel
    let scroller: Scroller?
    @State private var position = ScrollPosition()
    @State private var geometry: ScrollGeometry?
    @FocusState private var isFocused: Bool
    @State private var host = HostWindow()

    /// About one line of text, close to what Safari's arrow keys scroll.
    private static let lineStep: CGFloat = 40

    func body(content: Content) -> some View {
        content
            .scrollPosition($position)
            .onScrollGeometryChange(for: ScrollGeometry.self, of: { $0 }) { _, new in geometry = new }
            .focusable()
            .focusEffectDisabled()
            .focused($isFocused)
            .background(HostWindowReader(host: host))
            .onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow, .pageUp, .pageDown, .space, .home, .end]) { press in
                // A text field inside, like a property's value, keeps its keys.
                if (host.window?.firstResponder as? NSTextView)?.isFieldEditor == true { return .ignored }
                guard let target = target(for: press), let insets = geometry?.contentInsets else { return .ignored }
                // `scrollTo(point:)` counts from below the insets, where `contentOffset` counts from above them.
                let point = CGPoint(x: target.x + insets.leading, y: target.y + insets.top)
                withAnimation(.easeOut(duration: 0.15)) { position.scrollTo(point: point) }
                return .handled
            }
            .onAppear {
                // `scrollTo(y:)` counts from below the insets, so `y` lands right under the toolbar.
                scroller?.scrollToY = { y in position.scrollTo(y: y) }
                takePendingFocus()
            }
            .onChange(of: vault.pendingFocus, takePendingFocus)
    }

    private func takePendingFocus() {
        guard vault.pendingFocus == path else { return }
        vault.pendingFocus = nil
        // A view that appears in the same update that closes the quick switcher loses the keyboard to it, so
        // the focus is requested again until it sticks.
        Task {
            for _ in 0..<10 where !isFocused {
                isFocused = true
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }

    /// The content offset `press` scrolls to, or `nil` when the content doesn't scroll that way. A page keeps
    /// a line of the one before in sight, as Safari does.
    private func target(for press: KeyPress) -> CGPoint? {
        guard let geometry else { return nil }
        let insets = geometry.contentInsets
        // The visible rect includes the insets, such as the part of the note under the toolbar.
        let lowest = CGPoint(x: -insets.leading, y: -insets.top)
        let highest = CGPoint(
            x: max(lowest.x, geometry.contentSize.width + insets.trailing - geometry.visibleRect.width),
            y: max(lowest.y, geometry.contentSize.height + insets.bottom - geometry.visibleRect.height)
        )
        let page = max(geometry.containerSize.height - Self.lineStep, Self.lineStep)
        var target = geometry.contentOffset

        switch press.key {
        case .upArrow: target.y -= Self.lineStep
        case .downArrow: target.y += Self.lineStep
        case .leftArrow: target.x -= Self.lineStep
        case .rightArrow: target.x += Self.lineStep
        case .pageUp: target.y -= page
        case .pageDown: target.y += page
        case .space: target.y += press.modifiers.contains(.shift) ? -page : page
        case .home: target.y = lowest.y
        case .end: target.y = highest.y
        default: return nil
        }

        let scrollsSideways = highest.x > lowest.x
        let scrollsDown = highest.y > lowest.y
        if target.x != geometry.contentOffset.x, !scrollsSideways { return nil }
        if target.y != geometry.contentOffset.y, !scrollsDown { return nil }
        return CGPoint(x: min(max(target.x, lowest.x), highest.x), y: min(max(target.y, lowest.y), highest.y))
    }
}

/// The window the scroll view is in. Its first responder tells whether a field inside has the keyboard. The key
/// window can be a different window, or none at all while the app runs in the background.
@MainActor
private final class HostWindow {
    weak var window: NSWindow?
}

private struct HostWindowReader: NSViewRepresentable {
    let host: HostWindow

    func makeNSView(context: Context) -> ReaderView {
        ReaderView(host: host)
    }

    func updateNSView(_ view: ReaderView, context: Context) {}

    final class ReaderView: NSView {
        private let host: HostWindow

        init(host: HostWindow) {
            self.host = host
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            host.window = window
        }
    }
}
