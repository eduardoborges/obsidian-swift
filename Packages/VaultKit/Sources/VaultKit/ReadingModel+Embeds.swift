extension ReadingModel {
    /// A paragraph's runs as blocks. An embed on a line of its own, or one that isn't an image, becomes a
    /// block between the text before and after it, so it shows inside its list item, quote or callout. Images
    /// in the middle of a line stay in the text.
    static func paragraphBlocks(_ runs: [InlineRun]) -> [Block] {
        let cuts = runs.indices.filter { isBlockEmbed(at: $0, in: runs) }
        guard !cuts.isEmpty else { return [.paragraph(runs)] }

        var blocks: [Block] = []
        var start = runs.startIndex
        for cut in cuts {
            appendParagraph(runs[start..<cut], to: &blocks)
            if case .embed(let embed) = runs[cut].kind {
                blocks.append(.embed(embed))
            }
            start = cut + 1
        }
        appendParagraph(runs[start...], to: &blocks)
        return blocks
    }

    private static func isBlockEmbed(at index: Int, in runs: [InlineRun]) -> Bool {
        guard case .embed(let embed) = runs[index].kind else { return false }
        guard embed.kind == .image else { return true }

        // Indentation is already gone: the parser drops the spaces that start a continuation line.
        let before = runs[..<index].reversed().prefix { $0.kind != .lineBreak }
        let after = runs[(index + 1)...].prefix { $0.kind != .lineBreak }
        return before.allSatisfy(\.isBlank) && after.allSatisfy(\.isBlank)
    }

    /// The text between two cuts, without the line breaks and spaces left at its ends.
    private static func appendParagraph(_ slice: ArraySlice<InlineRun>, to blocks: inout [Block]) {
        var runs = Array(slice.drop { $0.isBlank || $0.kind == .lineBreak })
        while let last = runs.last, last.isBlank || last.kind == .lineBreak {
            runs.removeLast()
        }
        guard !runs.isEmpty else { return }

        if runs[0].kind == .text {
            runs[0].text = String(runs[0].text.drop { $0 == " " || $0 == "\t" })
        }
        if runs[runs.count - 1].kind == .text {
            runs[runs.count - 1].text = runs[runs.count - 1].text.trimmingSuffix { $0 == " " || $0 == "\t" }
        }
        blocks.append(.paragraph(runs))
    }
}

private extension InlineRun {
    var isBlank: Bool {
        kind == .text && text.allSatisfy { $0 == " " || $0 == "\t" }
    }
}
