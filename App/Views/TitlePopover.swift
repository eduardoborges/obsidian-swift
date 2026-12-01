import AppKit
import SwiftUI

extension View {
    /// A popover under the window's title, for a command in the title's menu. When the toolbar doesn't show the
    /// title, it hangs from the top of this view.
    func titlePopover<Content: View>(
        isPresented: Binding<Bool>,
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        modifier(TitlePopover(isPresented: isPresented, popoverContent: content))
    }
}

private struct TitlePopover<PopoverContent: View>: ViewModifier {
    @Binding var isPresented: Bool
    let popoverContent: () -> PopoverContent
    @State private var probe = TitleProbe()
    /// Where the popover points, kept after it closes so it doesn't move while it fades out.
    @State private var anchor = CGRect.zero
    @State private var isShown = false

    func body(content: Content) -> some View {
        content
            .background(TitleProbeView(probe: probe))
            .popover(
                isPresented: Binding(get: { isShown }, set: { if !$0 { isShown = false; isPresented = false } }),
                attachmentAnchor: .rect(.rect(anchor)),
                arrowEdge: .bottom,
                content: popoverContent
            )
            .onChange(of: isPresented, initial: true) {
                guard isPresented else {
                    isShown = false
                    return
                }
                // A new note's name reaches the title one turn after the change that opens the popover.
                Task {
                    guard isPresented else { return }
                    anchor = probe.titleFrame()
                    isShown = true
                }
            }
    }
}

/// Finds the window's title in the toolbar, since SwiftUI can't anchor a popover to it.
@MainActor private final class TitleProbe {
    weak var view: NSView?

    /// The title's frame in the probe's view, stretched down to the bottom of its subtitle so the arrow doesn't cover
    /// it, or the top middle of that view when the toolbar doesn't show the title.
    func titleFrame() -> CGRect {
        guard let view else { return .zero }
        let top = CGRect(x: view.bounds.midX, y: 0, width: 0, height: 0)
        guard let window = view.window, let titlebar = window.contentView?.superview, !window.title.isEmpty else {
            return top
        }
        // Matched by their text, because the toolbar's own views are private.
        let labels = Self.labels(in: titlebar, skipping: window.contentView)
        guard let title = labels.first(where: { $0.stringValue == window.title }) else { return top }
        var frame = view.convert(title.bounds, from: title)
        if !window.subtitle.isEmpty,
           let subtitle = labels.first(where: { $0 !== title && $0.stringValue == window.subtitle }) {
            frame.size.height = max(frame.maxY, view.convert(subtitle.bounds, from: subtitle).maxY) - frame.minY
        }
        return frame
    }

    private static func labels(in view: NSView, skipping content: NSView?) -> [NSTextField] {
        var labels: [NSTextField] = []
        for subview in view.subviews where subview !== content && !subview.isHidden {
            if let label = subview as? NSTextField {
                labels.append(label)
            }
            labels += Self.labels(in: subview, skipping: content)
        }
        return labels
    }
}

private struct TitleProbeView: NSViewRepresentable {
    let probe: TitleProbe

    func makeNSView(context: Context) -> NSView {
        let view = ProbeView()
        probe.view = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {}

    /// Flipped like SwiftUI's coordinates, so a frame converted into it works as the popover's anchor.
    private final class ProbeView: NSView {
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}
