import Markdown

extension ReadingModel {
    /// A paragraph's runs as blocks. An embed on a line of its own, or one that isn't an image, becomes a
    /// block between the text before and after it, so it shows inside its list item, quote or callout. Images
    /// in the middle of a line stay in the text.
    static func paragraphBlocks(_ runs: [InlineRun]) -> [Block] {
        paragraphPieces(runs).map(\.block)
    }

    /// Every embed in `blocks`, in reading order: on lines of their own, inside lines of text, in table cells,
    /// and in lists, quotes and callouts.
    public static func embeds(in blocks: [Block]) -> [Embed] {
        var embeds: [Embed] = []
        func add(_ runs: [InlineRun]) {
            for run in runs {
                if case .embed(let embed) = run.kind { embeds.append(embed) }
            }
        }
        for block in blocks {
            switch block {
            case .embed(let embed), .foundInEmbed(let embed, _, _): embeds.append(embed)
            case .heading(_, let runs), .paragraph(let runs): add(runs)
            case .list(let list): embeds += list.items.flatMap { Self.embeds(in: $0.blocks) }
            case .quote(let children): embeds += Self.embeds(in: children)
            case .callout(let callout):
                add(callout.title)
                embeds += Self.embeds(in: callout.blocks)
            case .table(let table): (table.header + table.rows.flatMap { $0 }).forEach(add)
            case .anchored(_, let block): embeds += Self.embeds(in: [block])
            case .footnotes(let footnotes): embeds += footnotes.flatMap { Self.embeds(in: $0.blocks) }
            case .details(let summary, let blocks, _):
                add(summary)
                embeds += Self.embeds(in: blocks)
            case .code, .rule, .html, .math, .found: break
            }
        }
        return embeds
    }

    /// Which of the blocks a top-level `markup` makes holds `line`, counted the way the parser counts. Only a
    /// paragraph split around embeds makes more than one.
    static func blockOffset(ofLine line: Int, in markup: Markup) -> Int {
        guard let paragraph = markup as? Paragraph, let start = paragraph.range?.lowerBound.line else { return 0 }
        let pieces = paragraphPieces(paragraphRuns(in: paragraph).runs)
        return pieces.lastIndex { $0.firstLine <= line - start } ?? 0
    }

    /// Each block with the paragraph line it starts on, counting from zero.
    private static func paragraphPieces(_ runs: [InlineRun]) -> [(block: Block, firstLine: Int)] {
        let cuts = runs.indices.filter { isBlockEmbed(at: $0, in: runs) }
        guard !cuts.isEmpty else { return [(.paragraph(runs), 0)] }

        var lines: [Int] = []
        var line = 0
        for run in runs {
            lines.append(line)
            if run.kind == .lineBreak { line += 1 }
        }

        var pieces: [(block: Block, firstLine: Int)] = []
        func appendParagraph(_ range: Range<Int>) {
            if let paragraph = trimmedParagraph(runs[range]) {
                pieces.append((paragraph.block, lines[paragraph.first]))
            }
        }
        var start = runs.startIndex
        for cut in cuts {
            appendParagraph(start..<cut)
            if case .embed(let embed) = runs[cut].kind {
                pieces.append((.embed(embed), lines[cut]))
            } else if case .math(isDisplay: true) = runs[cut].kind {
                pieces.append((.math(runs[cut].text), lines[cut]))
            }
            start = cut + 1
        }
        appendParagraph(start..<runs.endIndex)
        return pieces
    }

    private static func isBlockEmbed(at index: Int, in runs: [InlineRun]) -> Bool {
        // `$$…$$` shows displayed, on a line of its own, as in Obsidian.
        if case .math(isDisplay: true) = runs[index].kind { return true }
        guard case .embed(let embed) = runs[index].kind else { return false }
        guard embed.kind == .image else { return true }

        // Indentation is already gone: the parser drops the spaces that start a continuation line.
        let before = runs[..<index].reversed().prefix { $0.kind != .lineBreak }
        let after = runs[(index + 1)...].prefix { $0.kind != .lineBreak }
        return before.allSatisfy(\.isBlank) && after.allSatisfy(\.isBlank)
    }

    /// The text between two cuts, without the line breaks and spaces left at its ends, and the index of its
    /// first run. `nil` when nothing is left.
    private static func trimmedParagraph(_ slice: ArraySlice<InlineRun>) -> (block: Block, first: Int)? {
        guard let first = slice.firstIndex(where: { !($0.isBlank || $0.kind == .lineBreak) }) else { return nil }
        var runs = Array(slice[first...])
        while let last = runs.last, last.isBlank || last.kind == .lineBreak {
            runs.removeLast()
        }

        if runs[0].kind == .text {
            runs[0].text = String(runs[0].text.drop { $0 == " " || $0 == "\t" })
        }
        if runs[runs.count - 1].kind == .text {
            runs[runs.count - 1].text = runs[runs.count - 1].text.trimmingSuffix { $0 == " " || $0 == "\t" }
        }
        return (.paragraph(runs), first)
    }
}

private extension InlineRun {
    var isBlank: Bool {
        kind == .text && text.allSatisfy { $0 == " " || $0 == "\t" }
    }
}
