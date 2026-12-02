import SwiftUI
import VaultKit

/// HTML's `<details>` in reading view: a disclosure with its summary as the label, closed unless the tag says `open`.
struct DetailsBlockView: View {
    let summary: [InlineRun]
    let blocks: [Block]
    let context: BlockContext
    @State private var isExpanded: Bool

    init(summary: [InlineRun], blocks: [Block], isOpen: Bool, context: BlockContext) {
        self.summary = summary
        self.blocks = blocks
        self.context = context
        _isExpanded = State(initialValue: isOpen)
    }

    /// Room around the blocks for the find bar's rings, which the disclosure would clip at its edges. The group moves
    /// back by as much, so the text lines up with the note's.
    private static let ringRoom: CGFloat = 3

    var body: some View {
        DisclosureGroup(isExpanded: $isExpanded) {
            BlockStack(blocks: blocks, context: context, spacing: 10)
                .padding(.top, 6)
                .padding([.leading, .bottom, .trailing], Self.ringRoom)
                .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            Group {
                if summary.isEmpty {
                    // What a browser shows for a `<details>` without a summary.
                    Text("Details")
                } else {
                    InlineText(runs: summary, context: context)
                }
            }
            .padding(.leading, Self.ringRoom)
        }
        .padding(.horizontal, -Self.ringRoom)
        .padding(.bottom, isExpanded ? -Self.ringRoom : 0)
        // Find Next opens it on reaching a match inside.
        .onChange(of: blocks.holdsCurrentFindMatch, initial: true) { _, holdsMatch in
            if holdsMatch { isExpanded = true }
        }
    }
}

extension Color {
    /// A color from a `<span>`'s style.
    init(_ css: CSSColor) {
        self.init(.sRGB, red: css.red, green: css.green, blue: css.blue, opacity: css.opacity)
    }
}
