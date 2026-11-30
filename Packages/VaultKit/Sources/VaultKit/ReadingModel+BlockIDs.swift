import Markdown

/// Obsidian's block ids: ` ^id` at the end of a paragraph or list item, or `^id` on a line of its own after a
/// list, quote, callout or table. Reading view hides them and keeps them as places `[[Note#^id]]` can reach.
extension ReadingModel {
    /// A paragraph's runs without the ` ^id` that may end it, and that id.
    static func paragraphRuns(in paragraph: Paragraph) -> (runs: [InlineRun], blockID: String?) {
        var runs = runs(in: paragraph)
        let id = removeBlockID(from: &runs)
        return (runs, id)
    }

    /// Takes the ` ^id` off the end of a paragraph's runs, with the spaces before it, and returns the id.
    static func removeBlockID(from runs: inout [InlineRun]) -> String? {
        guard let last = runs.last, last.kind == .text, last.style.isEmpty, last.text.contains("^"),
              let match = last.text.firstMatch(of: BodyScan.blockIDPattern) else { return nil }
        // Without a space before it, the id needs a line of its own: in `**a**^id` it's text.
        if last.text[match.range].first == "^", runs.count > 1, runs[runs.count - 2].kind != .lineBreak {
            return nil
        }
        runs[runs.count - 1].text = String(last.text[..<match.range.lowerBound]).trimmingSuffix { $0 == " " || $0 == "\t" }
        while let end = runs.last, end.kind == .lineBreak || (end.kind == .text && end.text.isEmpty) {
            runs.removeLast()
        }
        return String(match.output.id)
    }

    /// The id of a paragraph that holds nothing but `^id`.
    static func loneBlockID(in markup: Markup) -> String? {
        guard let paragraph = markup as? Paragraph, paragraph.childCount == 1,
              let text = paragraph.child(at: 0) as? Markdown.Text,
              let match = text.string.wholeMatch(of: BodyScan.blockIDPattern) else { return nil }
        return String(match.output.id)
    }

    /// A `^id` line right under a table, with no blank line between them, reads as its last row.
    static func removeBlockIDRow(from table: inout TableBlock) -> String? {
        guard let row = table.rows.last, let cell = row.first, cell.count == 1, cell[0].kind == .text,
              row.dropFirst().allSatisfy(\.isEmpty),
              let match = cell[0].text.wholeMatch(of: BodyScan.blockIDPattern) else { return nil }
        table = TableBlock(alignments: table.alignments, header: table.header, rows: Array(table.rows.dropLast()))
        return String(match.output.id)
    }

    static func anchoringFirst(_ blocks: [Block], to id: String?) -> [Block] {
        guard let id, let first = blocks.first else { return blocks }
        return [.anchored(id: id, block: first)] + blocks.dropFirst()
    }

    /// `blocks` with the last one anchored to the id that `next` holds on its own, if it's such a line.
    static func anchoringLast(_ blocks: [Block], before next: Markup?) -> [Block] {
        guard let id = next.flatMap(loneBlockID(in:)), let last = blocks.last else { return blocks }
        return blocks.dropLast() + [.anchored(id: id, block: last)]
    }

    static func nextSibling(of markup: Markup) -> Markup? {
        guard let parent = markup.parent, markup.indexInParent + 1 < parent.childCount else { return nil }
        return parent.child(at: markup.indexInParent + 1)
    }
}
