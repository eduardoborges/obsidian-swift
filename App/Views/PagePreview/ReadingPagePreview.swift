import AppKit
import SwiftUI
import VaultKit

/// Marks a link's text in a paragraph, by its place in `PreviewableText.links`.
nonisolated struct PreviewLinkMarker: TextAttribute {
    let index: Int
}

/// Where a marked link's text sits in the paragraph, one rect per line it takes.
nonisolated struct PreviewLinkRect: Equatable, Sendable {
    let index: Int
    let rect: CGRect
}

extension InlineText {
    /// The paragraph with a marker on each link that has a note to preview, and those links in order. Nil when no
    /// link has one, so the paragraph stays a plain `Text`.
    static func previewable(_ runs: [InlineRun], context: BlockContext, typography: Typography) -> (text: Text, links: [NoteLink])? {
        var links: [NoteLink] = []
        var text: Text?
        var plain = AttributedString()
        func append(_ next: Text) {
            text = text.map { Text("\($0)\(next)") } ?? next
        }
        func flushPlain() {
            guard !plain.characters.isEmpty else { return }
            append(Text(plain))
            plain = AttributedString()
        }

        for run in runs {
            let piece = attributed([run], context: context, typography: typography)
            if let url = piece.runs.first?.link, let link = NoteLink(url: url),
               PagePreviewTarget(link, from: context.notePath, resolver: context.resolver) != nil {
                flushPlain()
                let text = Text(piece).customAttribute(PreviewLinkMarker(index: links.count))
                append(run.findMark.map(text.findMatch) ?? text)
                links.append(link)
            } else if let mark = run.findMark {
                flushPlain()
                append(Text(piece).findMatch(mark))
            } else {
                plain += piece
            }
        }
        guard !links.isEmpty else { return nil }
        flushPlain()
        return text.map { ($0, links) }
    }
}

/// A paragraph whose links show a page preview once the pointer rests on them, as in Obsidian's reading view, where
/// no key needs to be held. The text draws as any other: the link rects come from the layout `Text` publishes.
struct PreviewableText: View {
    let text: Text
    let links: [NoteLink]
    let context: BlockContext
    @State private var rects: [PreviewLinkRect] = []
    @State private var hover = PagePreviewHover<HoveredLink>()
    @State private var shown: HoveredLink?
    @State private var waiting: Task<Void, Never>?
    /// Watches for Escape while a preview is up, since the popover doesn't take the keyboard.
    @State private var escapeMonitor: Any?
    @Environment(\.typography) private var typography

    /// A link by its place in `links`, with the rect of the line the pointer found it on, for the popover's arrow.
    nonisolated struct HoveredLink: Equatable, Identifiable, Sendable {
        let index: Int
        let rect: CGRect

        var id: Int { index }

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.index == rhs.index
        }
    }

    var body: some View {
        text
            .lineSpacing(typography.lineSpacing)
            .fixedSize(horizontal: false, vertical: true)
            .backgroundPreferenceValue(Text.LayoutKey.self) { layouts in
                GeometryReader { proxy in
                    let found = Self.linkRects(in: layouts, proxy: proxy)
                    Color.clear
                        .onChange(of: found, initial: true) { rects = found }
                }
            }
            .onContinuousHover { phase in
                switch phase {
                case .active(let point):
                    let link = rects.first { $0.rect.contains(point) }
                    pointer(onto: link.map { HoveredLink(index: $0.index, rect: $0.rect) })
                case .ended:
                    pointer(onto: nil)
                }
            }
            .popover(item: $shown, attachmentAnchor: .rect(.rect(shown?.rect ?? .zero)), arrowEdge: .bottom) { hovered in
                preview(of: hovered)
            }
            .onChange(of: shown) {
                if shown == nil {
                    stopWatchingEscape()
                    // Closed by a click elsewhere, which the hover rules have to hear about.
                    if hover.shown != nil {
                        close()
                    }
                } else {
                    watchEscape()
                }
            }
            .onDisappear(perform: close)
    }

    @ViewBuilder
    private func preview(of hovered: HoveredLink) -> some View {
        if links.indices.contains(hovered.index), let vault = context.vault,
           let target = PagePreviewTarget(links[hovered.index], from: context.notePath, resolver: context.resolver) {
            let link = links[hovered.index]
            PagePreviewView(
                target: target,
                vault: vault,
                onOpen: {
                    close()
                    vault.follow(link, from: context.notePath)
                },
                onFollow: { inner in
                    close()
                    vault.follow(inner, from: target.item.path)
                },
                onPointerInside: { isInside in
                    react(to: hover.pointerInPreview(isInside))
                }
            )
        }
    }

    private func pointer(onto link: HoveredLink?) {
        react(to: hover.pointerMoved(onto: link))
    }

    private func react(to wait: PagePreviewHover<HoveredLink>.Wait) {
        switch wait {
        case .nothing:
            return
        case .open:
            waiting?.cancel()
            waiting = Task {
                try? await Task.sleep(for: PagePreviewHover<HoveredLink>.openDelay)
                guard !Task.isCancelled, let link = hover.openDelayEnded() else { return }
                shown = link
            }
        case .close:
            waiting?.cancel()
            waiting = Task {
                try? await Task.sleep(for: PagePreviewHover<HoveredLink>.closeDelay)
                guard !Task.isCancelled, hover.closeDelayEnded() else { return }
                shown = nil
            }
        }
    }

    private func close() {
        waiting?.cancel()
        waiting = nil
        hover.close()
        shown = nil
        stopWatchingEscape()
    }

    private func watchEscape() {
        guard escapeMonitor == nil else { return }
        escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // 53 is Escape.
            guard event.keyCode == 53 else { return event }
            MainActor.assumeIsolated { close() }
            return nil
        }
    }

    private func stopWatchingEscape() {
        if let escapeMonitor {
            NSEvent.removeMonitor(escapeMonitor)
        }
        escapeMonitor = nil
    }

    /// The marked runs' rects in this view, from the layout of the one `Text` inside it.
    private static func linkRects(in layouts: Text.LayoutKey.Value, proxy: GeometryProxy) -> [PreviewLinkRect] {
        var rects: [PreviewLinkRect] = []
        for anchored in layouts {
            let origin = proxy[anchored.origin]
            for line in anchored.layout {
                for run in line {
                    guard let marker = run[PreviewLinkMarker.self] else { continue }
                    let rect = run.typographicBounds.rect.offsetBy(dx: origin.x, dy: origin.y)
                    rects.append(PreviewLinkRect(index: marker.index, rect: rect))
                }
            }
        }
        return rects
    }
}
