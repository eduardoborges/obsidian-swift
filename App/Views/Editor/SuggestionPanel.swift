import AppKit
import SwiftUI

/// A row of the suggestion list, ready to show.
struct SuggestionRow: Identifiable {
    let id: Int
    let symbol: String
    /// The matched letters are bold.
    let title: AttributedString
    /// The folder, or the note a heading or block is in.
    let detail: String?
    /// A heading's level or a tag's count, on the trailing edge.
    let badge: String?
    /// The whole text and the file's path, which the row may cut short.
    let help: String
    let accessibilityLabel: String
}

/// One of Obsidian's hints under the rows: `#` and "to link heading".
struct SuggestionHint: Hashable {
    let key: String
    let text: String
}

/// What `SuggestionPanel` shows. The editor keeps the keyboard and moves the selection with the arrow keys.
@Observable
final class SuggestionListModel {
    var rows: [SuggestionRow] = []
    /// Nil while no row is selected.
    var selection: Int? = 0
    var hints: [SuggestionHint] = []
    /// Shows in place of the rows when there are none.
    var message: String?
    /// Past this many rows, the list scrolls.
    var maxVisibleRows = 10
    @ObservationIgnored var onPick: (Int) -> Void = { _ in }
    /// Where the pointer was when the panel last laid out its rows.
    @ObservationIgnored var restingPointer: NSPoint?

    static let rowHeight: CGFloat = 40
    static let footerHeight: CGFloat = 28
    static let padding: CGFloat = 5
    /// Wide enough for the three hints under file suggestions on one line.
    static let width: CGFloat = 440

    /// The panel's height for what it shows now.
    var height: CGFloat {
        let rowsHeight = rows.isEmpty ? Self.rowHeight : CGFloat(min(rows.count, maxVisibleRows)) * Self.rowHeight
        return rowsHeight + 2 * Self.padding + (hints.isEmpty ? 0 : Self.footerHeight)
    }

    var scrolls: Bool {
        rows.count > maxVisibleRows
    }

    /// The pointer came over row `id`. Rows that slide under a pointer that hasn't moved, as when the panel opens or
    /// shrinks, leave the selection where the keyboard put it, as in Obsidian. So does a row left over from a longer
    /// list while the panel shrinks.
    func hover(over id: Int, pointer: NSPoint = NSEvent.mouseLocation) {
        guard pointer != restingPointer, rows.indices.contains(id) else { return }
        selection = id
    }
}

/// A borderless window under the caret, like `NSTextView`'s completion window. It never takes the keyboard, so
/// typing goes on in the editor while it shows.
final class SuggestionPanel: NSPanel {
    let model: SuggestionListModel

    init(model: SuggestionListModel) {
        self.model = model
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = true
        isReleasedWhenClosed = false
        animationBehavior = .utilityWindow
        let host = FirstClickHostingView(rootView: SuggestionListView(model: model))
        host.sizingOptions = []
        contentView = host
        setAccessibilityLabel("Suggestions")
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// Puts the panel under `anchor`, a rectangle on screen. When it doesn't fit there, it goes above if the window has
    /// more room above, so the list stays inside the window like Obsidian's. The screen comes first, though: the list
    /// takes the other side when only that side fits on screen, and moves onto the screen when neither does.
    func show(below anchor: NSRect, attachedTo parent: NSWindow) {
        let size = NSSize(width: SuggestionListModel.width, height: model.height)
        let screen = (parent.screen ?? NSScreen.main)?.visibleFrame ?? .infinite
        let visible = parent.frame.intersection(screen)
        let bounds = visible.isEmpty ? parent.frame : visible
        let below = anchor.minY - size.height - 4
        let above = anchor.maxY + 4
        let roomBelow = anchor.minY - 4 - bounds.minY
        let roomAbove = bounds.maxY - (anchor.maxY + 4)
        var goesAbove = roomBelow < size.height && roomAbove > roomBelow
        func fitsOnScreen(_ y: CGFloat) -> Bool { y >= screen.minY && y + size.height <= screen.maxY }
        if !fitsOnScreen(goesAbove ? above : below), fitsOnScreen(goesAbove ? below : above) {
            goesAbove.toggle()
        }
        var origin = NSPoint(x: anchor.minX - SuggestionListModel.padding - 12, y: goesAbove ? above : below)
        origin.x = min(max(origin.x, bounds.minX), bounds.maxX - size.width)
        origin.x = min(max(origin.x, screen.minX), screen.maxX - size.width)
        origin.y = min(max(origin.y, screen.minY), screen.maxY - size.height)
        model.restingPointer = NSEvent.mouseLocation
        setFrame(NSRect(origin: origin, size: size), display: true)
        if self.parent !== parent {
            self.parent?.removeChildWindow(self)
            parent.addChildWindow(self, ordered: .above)
        }
        orderFront(nil)
    }

    func hide() {
        parent?.removeChildWindow(self)
        orderOut(nil)
    }
}

/// The window never becomes key, so a click on a row has to act on its own, without first activating the window.
private final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private struct SuggestionListView: View {
    let model: SuggestionListModel
    private static let cornerRadius: CGFloat = 12

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                if model.rows.isEmpty, let message = model.message {
                    Text(message)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: SuggestionListModel.rowHeight)
                } else if model.scrolls {
                    ScrollViewReader { proxy in
                        ScrollView {
                            VStack(spacing: 0) { rows }
                        }
                        .frame(height: CGFloat(model.maxVisibleRows) * SuggestionListModel.rowHeight)
                        .onChange(of: model.selection) { _, selection in
                            if let selection { proxy.scrollTo(selection) }
                        }
                    }
                } else {
                    rows
                }
            }
            .padding(SuggestionListModel.padding)

            if !model.hints.isEmpty {
                Divider()
                HStack(spacing: 14) {
                    ForEach(model.hints, id: \.self) { hint in
                        Text("\(Text("Type \(hint.key)").fontWeight(.semibold)) \(hint.text)")
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)
                .frame(height: SuggestionListModel.footerHeight - 1)
                .accessibilityElement(children: .combine)
            }
        }
        .frame(width: SuggestionListModel.width, height: model.height, alignment: .top)
        .glassEffect(.regular, in: .rect(cornerRadius: Self.cornerRadius))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Suggestions")
    }

    private var rows: some View {
        ForEach(model.rows) { row in
            Button {
                model.onPick(row.id)
            } label: {
                SuggestionRowView(row: row, isSelected: row.id == model.selection)
            }
            .buttonStyle(.plain)
            .focusable(false)
            .onHover { inside in
                if inside { model.hover(over: row.id) }
            }
            .help(row.help)
            .accessibilityLabel(row.accessibilityLabel)
            .accessibilityAddTraits(row.id == model.selection ? .isSelected : [])
            .id(row.id)
        }
    }
}

private struct SuggestionRowView: View {
    let row: SuggestionRow
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: row.symbol)
                .foregroundStyle(isSelected ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                .frame(width: 20)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(row.title)
                    .lineLimit(1)
                    .truncationMode(.tail)
                if let detail = row.detail {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            Spacer(minLength: 4)
            if let badge = row.badge {
                Text(badge)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 8)
        .frame(height: SuggestionListModel.rowHeight)
        .foregroundStyle(isSelected ? Color(nsColor: .alternateSelectedControlTextColor) : .primary)
        .background(
            isSelected ? Color(nsColor: .selectedContentBackgroundColor) : .clear,
            in: .rect(cornerRadius: 7)
        )
        .contentShape(.rect)
    }
}
