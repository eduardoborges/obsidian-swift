import SwiftUI
import VaultKit

struct ReadingView: View {
    let note: NoteSession
    let vault: VaultModel

    var body: some View {
        let blocks = ReadingModel.blocks(for: note.text)

        ScrollViewReader { proxy in
            ScrollView {
                BlockStack(blocks: blocks, context: context, identifiesBlocks: true)
                    .font(.system(size: Typography.bodySize))
                    .frame(maxWidth: Typography.readableWidth, alignment: .leading)
                    .padding(.horizontal, Typography.horizontalMargin)
                    .padding(.vertical, 28)
                    .frame(maxWidth: .infinity)
                    .textSelection(.enabled)
            }
            .onAppear {
                scrollToPendingAnchor(with: proxy)
                scrollToPendingSelection(with: proxy)
            }
            .onChange(of: vault.pendingSelection) {
                scrollToPendingSelection(with: proxy)
            }
        }
        .environment(\.openURL, OpenURLAction { url in
            guard let destination = NoteLink(url: url) else { return .systemAction }
            switch destination {
            case .wiki(let link): vault.follow(link)
            case .path(let path): vault.follow(markdownPath: path)
            }
            return .handled
        })
    }

    private var context: BlockContext {
        BlockContext(resolver: vault.resolver, notePath: note.item.path)
    }

    private func scrollToPendingAnchor(with proxy: ScrollViewProxy) {
        guard let anchor = vault.pendingAnchor, anchor.path == note.item.path else { return }
        vault.pendingAnchor = nil
        proxy.scrollTo(HeadingID(anchor.heading), anchor: .top)
    }

    private func scrollToPendingSelection(with proxy: ScrollViewProxy) {
        guard let selection = vault.pendingSelection, selection.path == note.item.path else { return }
        vault.pendingSelection = nil
        guard let index = ReadingModel.blockIndex(containingLine: selection.line, in: note.text) else { return }
        withAnimation {
            proxy.scrollTo(BlockID(index: index), anchor: .center)
        }
    }
}

struct BlockContext {
    let resolver: LinkResolver
    /// The note being read, which Markdown image paths are relative to.
    var notePath = ""
}

/// Matches `[[Note#Heading]]` to a heading the way Obsidian does: by text, ignoring case.
struct HeadingID: Hashable {
    let key: String
    init(_ heading: String) {
        key = heading.precomposedStringWithCanonicalMapping.lowercased()
    }
}

/// A top-level block in reading view, by its index in `ReadingModel.blocks(for:)`.
struct BlockID: Hashable {
    let index: Int
}

private struct BlockStack: View {
    let blocks: [Block]
    let context: BlockContext
    var spacing: CGFloat = 14
    /// Tags each block with a `BlockID`, for the top level of a note.
    var identifiesBlocks = false

    var body: some View {
        VStack(alignment: .leading, spacing: spacing) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { index, block in
                if identifiesBlocks {
                    // On a background, so a heading inside keeps its own `HeadingID` to scroll to.
                    BlockView(block: block, isFirst: index == 0, context: context)
                        .background { Color.clear.id(BlockID(index: index)) }
                } else {
                    BlockView(block: block, isFirst: index == 0, context: context)
                }
            }
        }
    }
}

private struct BlockView: View {
    let block: Block
    let isFirst: Bool
    let context: BlockContext

    var body: some View {
        switch block {
        case .heading(let level, let runs):
            inline(runs)
                .font(.system(size: Typography.headingSize(level: level), weight: .bold))
                .foregroundStyle(level >= 6 ? .secondary : .primary)
                .padding(.top, isFirst ? 0 : (level <= 2 ? 12 : 6))
                .id(HeadingID(runs.plainText))
                .accessibilityAddTraits(.isHeader)

        case .paragraph(let runs):
            inline(runs)

        case .embed(let embed):
            EmbedView(embed: embed, context: context)

        case .list(let list):
            ListView(list: list, context: context)

        case .quote(let blocks):
            HStack(alignment: .top, spacing: 14) {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(.tint)
                    .frame(width: 3)
                BlockStack(blocks: blocks, context: context, spacing: 10)
                    .foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)

        case .callout(let callout):
            CalloutView(callout: callout, context: context)

        case .code(let language, let code):
            CodeBlockView(language: language, code: code)

        case .table(let table):
            TableView(table: table, context: context)

        case .rule:
            Divider().padding(.vertical, 6)

        case .html(let html):
            Text(html)
                .font(.system(size: Typography.codeSize, design: .monospaced))
                .foregroundStyle(.secondary)
        }
    }

    private func inline(_ runs: [InlineRun]) -> some View {
        InlineText(runs: runs, context: context)
    }
}

struct InlineText: View {
    let runs: [InlineRun]
    let context: BlockContext

    var body: some View {
        Text(attributed)
            .lineSpacing(Typography.lineSpacing)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var attributed: AttributedString {
        runs.reduce(into: AttributedString()) { result, run in
            var piece = AttributedString(run.text)
            var intent: InlinePresentationIntent = []
            if run.style.contains(.bold) { intent.insert(.stronglyEmphasized) }
            if run.style.contains(.italic) { intent.insert(.emphasized) }
            if run.style.contains(.strikethrough) { intent.insert(.strikethrough) }

            switch run.kind {
            case .text, .lineBreak:
                break
            case .code:
                intent.insert(.code)
                piece.backgroundColor = Color.secondary.opacity(0.14)
            case .link(let destination):
                piece.link = NoteLink.url(forMarkdownDestination: destination)
            case .wikiLink(let link):
                piece.link = NoteLink.wiki(link).url
                if context.resolver.resolve(link) == nil {
                    piece.foregroundColor = Color.accentColor.opacity(0.55)
                }
            case .tag:
                piece.foregroundColor = .purple
                piece.backgroundColor = Color.purple.opacity(0.12)
            case .embed(let embed):
                // An embed the line can't show, as in a table cell, reads as a link to its file.
                piece.link = embed.linkURL
                if embed.remoteURL == nil, context.file(for: embed) == nil {
                    piece.foregroundColor = Color.accentColor.opacity(0.55)
                }
            }

            if !intent.isEmpty {
                piece.inlinePresentationIntent = intent
            }
            result += piece
        }
    }
}

private struct ListView: View {
    let list: ListBlock
    let context: BlockContext

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(list.items.enumerated()), id: \.offset) { index, item in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    marker(for: item, number: list.start + index)
                        .frame(minWidth: 18, alignment: .trailing)
                    BlockStack(blocks: item.blocks, context: context, spacing: 6)
                        .strikethrough(item.isDone == true)
                        .foregroundStyle(item.isDone == true ? .secondary : .primary)
                }
            }
        }
        .padding(.leading, 4)
    }

    @ViewBuilder
    private func marker(for item: ListBlock.Item, number: Int) -> some View {
        if let isDone = item.isDone {
            Image(systemName: isDone ? "checkmark.square.fill" : "square")
                .foregroundStyle(isDone ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                .accessibilityLabel(isDone ? "Done" : "Not done")
        } else if list.isOrdered {
            Text("\(number).").monospacedDigit().foregroundStyle(.secondary)
        } else {
            Text("•").foregroundStyle(.secondary)
        }
    }
}

private struct CalloutView: View {
    let callout: Callout
    let context: BlockContext

    var body: some View {
        let style = CalloutStyle(kind: callout.kind)

        VStack(alignment: .leading, spacing: 8) {
            Label {
                if callout.title.isEmpty {
                    Text(callout.kind.capitalized)
                } else {
                    InlineText(runs: callout.title, context: context)
                }
            } icon: {
                Image(systemName: style.symbol)
            }
            .font(.system(size: Typography.bodySize, weight: .semibold))
            .foregroundStyle(style.color)

            BlockStack(blocks: callout.blocks, context: context, spacing: 8)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(style.color.opacity(0.1), in: .rect(cornerRadius: 10))
    }
}

/// Obsidian's callout types, with SF Symbols in place of its Lucide icons.
private struct CalloutStyle {
    let color: Color
    let symbol: String

    init(kind: String) {
        switch kind {
        case "abstract", "summary", "tldr": (color, symbol) = (.cyan, "doc.text")
        case "info": (color, symbol) = (.blue, "info.circle")
        case "todo": (color, symbol) = (.blue, "checkmark.circle")
        case "tip", "hint", "important": (color, symbol) = (.cyan, "flame")
        case "success", "check", "done": (color, symbol) = (.green, "checkmark")
        case "question", "help", "faq": (color, symbol) = (.orange, "questionmark.circle")
        case "warning", "caution", "attention": (color, symbol) = (.orange, "exclamationmark.triangle")
        case "failure", "fail", "missing": (color, symbol) = (.red, "xmark")
        case "danger", "error": (color, symbol) = (.red, "bolt")
        case "bug": (color, symbol) = (.red, "ladybug")
        case "example": (color, symbol) = (.purple, "list.bullet")
        case "quote", "cite": (color, symbol) = (.gray, "quote.opening")
        default: (color, symbol) = (.blue, "pencil")
        }
    }
}

private struct CodeBlockView: View {
    let language: String?
    let code: String

    var body: some View {
        ScrollView(.horizontal) {
            Text(code)
                .font(.system(size: Typography.codeSize, design: .monospaced))
                .lineSpacing(3)
                .padding(14)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 10))
        .overlay(alignment: .topTrailing) {
            if let language {
                Text(language)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .padding(8)
            }
        }
    }
}

private struct TableView: View {
    let table: TableBlock
    let context: BlockContext

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
            GridRow {
                ForEach(Array(table.header.enumerated()), id: \.offset) { column, runs in
                    cell(runs, column: column)
                        .fontWeight(.semibold)
                        .background(.quaternary.opacity(0.5))
                }
            }
            ForEach(Array(table.rows.enumerated()), id: \.offset) { _, row in
                Divider()
                GridRow {
                    ForEach(Array(row.enumerated()), id: \.offset) { column, runs in
                        cell(runs, column: column)
                    }
                }
            }
        }
        .fixedSize(horizontal: true, vertical: false)
        .clipShape(.rect(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.separator))
    }

    private func cell(_ runs: [InlineRun], column: Int) -> some View {
        InlineText(runs: runs, context: context)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: alignment(of: column))
    }

    private func alignment(of column: Int) -> Alignment {
        switch table.alignments.indices.contains(column) ? table.alignments[column] : .leading {
        case .leading: .leading
        case .center: .center
        case .trailing: .trailing
        }
    }
}

private struct EmbedView: View {
    let embed: Embed
    let context: BlockContext
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: min(image.size.width, Typography.readableWidth))
                    .clipShape(.rect(cornerRadius: 8))
            } else if let file = context.file(for: embed) {
                Label(file.name, systemImage: "photo.badge.exclamationmark")
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 10))
                    .help("This file can't be shown as an image.")
            } else {
                InlineText(runs: [InlineRun(text: embed.displayText, kind: .embed(embed))], context: context)
            }
        }
        .task(id: embed) {
            image = context.file(for: embed).flatMap { NSImage(contentsOf: $0.url) }
        }
    }
}
