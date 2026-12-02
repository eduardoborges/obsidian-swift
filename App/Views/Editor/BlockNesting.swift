import Foundation
import VaultKit

/// Where quotes and callouts go in the editor when one sits inside another: each box or bar starts inside the one
/// around it, and the lists in a quote or callout start from its text.
nonisolated struct BlockNesting {
    /// Distances from the edges of a line, the text container's padding aside.
    struct Frame {
        /// To the left side of a callout's box, or to the space a quote's bar sits in.
        let boxInset: CGFloat
        /// To the right side of a callout's box.
        let boxTrailing: CGFloat
        /// To where the text inside starts.
        let textIndent: CGFloat
        /// To where the text inside ends, on the right.
        let textTrailing: CGFloat
        let isCallout: Bool

        /// These distances were picked for 15-point text and grow and shrink with the font size.
        init(isCallout: Bool, inside parent: Frame?, typography: Typography) {
            let calloutIndent = typography.scaled(36)
            let calloutTrailing = typography.scaled(14)
            let quoteIndent = typography.scaled(20)
            // How far a nested box starts left of the text around it, so their edges don't line up.
            let nestedOverhang = typography.scaled(4)

            self.isCallout = isCallout
            boxInset = parent.map { max($0.textIndent - nestedOverhang, 0) } ?? 0
            if isCallout {
                boxTrailing = parent.map { max($0.textTrailing - nestedOverhang, 0) } ?? 0
                textIndent = boxInset + calloutIndent
                textTrailing = boxTrailing + calloutTrailing
            } else {
                boxTrailing = parent?.boxTrailing ?? 0
                textIndent = boxInset + quoteIndent
                textTrailing = parent?.textTrailing ?? 0
            }
        }
    }

    /// The frame of each quote or callout, by its index in the blocks.
    private(set) var frames: [Int: Frame] = [:]
    /// The frame of the innermost quote or callout around each block that has one, by its index in the blocks.
    private(set) var containers: [Int: Frame] = [:]

    /// `blocks` in the order of the note, with each quote before what's inside it, as `LivePreview` lists them.
    init(_ blocks: [LivePreview.Block], typography: Typography) {
        var open: [(range: NSRange, frame: Frame)] = []
        for (index, block) in blocks.enumerated() {
            while let innermost = open.last, !NSLocationInRange(block.range.location, innermost.range) {
                open.removeLast()
            }
            let parent = open.last?.frame
            if let parent {
                containers[index] = parent
            }
            switch block.kind {
            case .quote, .callout:
                let frame = Frame(isCallout: block.kind != .quote, inside: parent, typography: typography)
                frames[index] = frame
                open.append((block.range, frame))
            default:
                break
            }
        }
    }
}
