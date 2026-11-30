import SwiftUI
import VaultKit

struct ReadingView: View {
    let note: NoteSession
    let vault: VaultModel
    let properties: PropertiesPanelModel
    @Environment(\.undoManager) private var undoManager
    @State private var propertyWriter: ReadingPropertyWriter?

    var body: some View {
        let blocks = ReadingModel.blocks(for: note.text, strictLineBreaks: vault.config.strictLineBreaks)

        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    propertiesSection
                    BlockStack(blocks: blocks, context: context, identifiesBlocks: true)
                }
                    .font(.system(size: Typography.bodySize))
                    .frame(maxWidth: Typography.lineWidth(readable: vault.config.readableLineLength), alignment: .leading)
                    .padding(.horizontal, Typography.horizontalMargin)
                    .padding(.vertical, 28)
                    .frame(maxWidth: .infinity)
                    .textSelection(.enabled)
                    .environment(\.showsPagePreviews, true)
            }
            .scrollsWithKeyboard(takingFocusFor: note.item.path, in: vault)
            .onAppear {
                scrollToPendingAnchor(with: proxy)
                scrollToPendingSelection(with: proxy)
            }
            .onChange(of: vault.pendingSelection) {
                scrollToPendingSelection(with: proxy)
            }
            // A link to the note already open changes only the anchor.
            .onChange(of: vault.pendingAnchor) {
                scrollToPendingAnchor(with: proxy)
            }
        }
        .onChange(of: note.text, initial: true) {
            properties.properties = NoteProperties.read(note.text)
            propertyWriter?.noteTextDidChange()
        }
        // The vault's resolver changes with its files, so a link pill dims or lights up as its note goes or comes.
        .onChange(of: vault.tree, initial: true) {
            properties.resolver = vault.resolver
        }
        .onAppear {
            // Edits here change the note's text, which saves itself like the editor's does.
            let writer = ReadingPropertyWriter(note: note, undoManager: undoManager)
            propertyWriter = writer
            #if DEBUG
            EditorDriver.readingWriter = writer
            #endif
            properties.write = { edit in writer.write(edit) }
            properties.follow = { [vault, note] link in vault.follow(link, from: note.item.path) }
            properties.leave = nil
        }
        // The window's undo manager can come after the view appears, or change with the window.
        .onChange(of: undoManager) {
            propertyWriter?.undoManager = undoManager
        }
        .onDisappear {
            // The steps would change a note that isn't showing anymore.
            if let propertyWriter {
                undoManager?.removeAllActions(withTarget: propertyWriter)
            }
            // Like a section moved or a mention linked from a side pane.
            note.removeUndoSteps(from: undoManager)
        }
        .focusedSceneValue(\.embeddedFiles, EmbeddedFiles(blocks: blocks, context: context))
        .environment(\.openURL, OpenURLAction { url in
            guard let destination = NoteLink(url: url) else { return .systemAction }
            vault.follow(destination, from: note.item.path)
            return .handled
        })
    }

    private var context: BlockContext {
        var context = BlockContext(resolver: vault.resolver, notePath: note.item.path, vault: vault)
        if let propertyWriter {
            context.toggleTask = { line in propertyWriter.toggleTask(atLine: line) }
        }
        return context
    }

    /// The panel above the blocks, or the YAML itself when the vault shows properties as source.
    @ViewBuilder private var propertiesSection: some View {
        switch properties.settings.display {
        case .visible where properties.isVisible:
            PropertiesPanel(model: properties)
        case .source:
            if let frontmatter = Frontmatter.find(in: note.text) {
                CodeBlockView(language: "yaml", code: String(note.text[frontmatter.yamlRange]).trimmingCharacters(in: .newlines))
            }
        default:
            EmptyView()
        }
    }

    /// Scrolls to the top-level block that holds the heading or block the anchor names, which tells apart two
    /// headings with the same name. A heading inside a callout or list scrolls to that callout or list. Without
    /// an anchor the note shows from the top.
    private func scrollToPendingAnchor(with proxy: ScrollViewProxy) {
        guard let anchor = vault.pendingAnchor, anchor.path == note.item.path else { return }
        vault.pendingAnchor = nil
        let located = anchor.line.flatMap { AnchorLocator.locate(headingOnLine: $0, in: note.text) }
            ?? anchor.subpath.flatMap { AnchorLocator.locate($0, in: note.text) }
        let found = located.flatMap { ReadingModel.blockIndex(containingLine: $0.line, in: note.text) }
        proxy.scrollTo(BlockID(index: found ?? 0), anchor: .top)
        if let located, found != nil {
            announce(located)
        }
        // A heading the locator can't match, but reading view shows with the same text, still counts.
        if found == nil, case .headings(let path)? = anchor.subpath, let heading = path.last {
            proxy.scrollTo(HeadingID(heading), anchor: .top)
        }
    }

    /// Tells VoiceOver where a link went, since scrolling leaves its cursor on the link. It reads the first line
    /// of the heading or block, without the heading's `#` marks or a block's `^id`.
    private func announce(_ anchor: AnchorLocator.Anchor) {
        let line = note.text[anchor.range].prefix { !$0.isNewline }
            .replacing(/^\s*#{1,6}\s+/, with: "")
            .replacing(/\s+\^[A-Za-z0-9-]+\s*$/, with: "")
            .trimmingCharacters(in: .whitespaces)
        guard !line.isEmpty else { return }
        AccessibilityNotification.Announcement("Scrolled to \(line)").post()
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
    /// Opens embedded files, and its index says when one changes on disk.
    var vault: VaultModel?
    /// Checks or unchecks the task on a zero-based line of the note at `notePath`. Set only where the blocks are that
    /// note's own, so a canvas card or a table cell shows its boxes without toggling them.
    var toggleTask: ((Int) -> Void)?
}

/// Matches `[[Note#Heading]]` to a heading the way Obsidian does: by text, ignoring case.
struct HeadingID: Hashable {
    let key: String
    init(_ heading: String) {
        key = heading.precomposedStringWithCanonicalMapping.lowercased()
    }
}

/// Matches `[[Note#^id]]` to the block whose id it is, ignoring case like `HeadingID`.
struct BlockAnchorID: Hashable {
    let key: String
    init(_ id: String) {
        key = id.lowercased()
    }
}

/// A top-level block in reading view, by its index in `ReadingModel.blocks(for:)`.
struct BlockID: Hashable {
    let index: Int
}

struct BlockStack: View {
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
    /// A code block's view, like a base's table, can't go in a picture, so a still shows the code.
    @Environment(\.rendersStill) private var rendersStill

    var body: some View {
        switch block {
        case .heading(let level, let runs):
            inline(runs)
                .font(.system(size: Typography.headingSize(level: level), weight: .bold))
                .environment(\.mathFontSize, Typography.headingSize(level: level))
                .foregroundStyle(level >= 6 ? .secondary : .primary)
                .padding(.top, isFirst ? 0 : (level <= 2 ? 12 : 6))
                .id(HeadingID(runs.plainText))
                .accessibilityAddTraits(.isHeader)

        case .paragraph(let runs) where runs.isEmpty:
            // What's left of a line that held only `^id`, kept so the id has a place.
            Color.clear.frame(height: 0)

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
            if !rendersStill, let view = language.flatMap({ CodeBlockViews.registered[$0] }) {
                view(code, context)
            } else {
                CodeBlockView(language: language, code: code)
            }

        case .table(let table):
            TableView(table: table, context: context)

        case .rule:
            Divider().padding(.vertical, 6)

        case .html(let html):
            Text(html)
                .font(.system(size: Typography.codeSize, design: .monospaced))
                .foregroundStyle(.secondary)

        case .math(let tex):
            MathBlockView(tex: tex)

        case .anchored(let id, let block):
            // On a background, so a heading inside keeps its own `HeadingID` to scroll to.
            BlockView(block: block, isFirst: isFirst, context: context)
                .background { Color.clear.id(BlockAnchorID(id)) }
        }
    }

    private func inline(_ runs: [InlineRun]) -> some View {
        InlineText(runs: runs, context: context)
    }
}

struct InlineText: View {
    let runs: [InlineRun]
    let context: BlockContext
    @Environment(\.showsPagePreviews) private var showsPagePreviews
    @Environment(\.rendersStill) private var rendersStill

    var body: some View {
        if runs.contains(where: { context.imageLocation(for: $0) != nil || $0.isMath }) {
            InlineImageText(runs: runs, context: context)
        } else if showsPagePreviews, !rendersStill, context.vault?.showsPagePreviews == true,
                  let previewable = Self.previewable(runs, context: context) {
            PreviewableText(text: previewable.text, links: previewable.links, context: context)
        } else {
            Text(Self.attributed(runs, context: context))
                .lineSpacing(Typography.lineSpacing)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Also used for the text around images in a line.
    static func attributed(_ runs: [InlineRun], context: BlockContext) -> AttributedString {
        runs.reduce(into: AttributedString()) { result, run in
            var piece = AttributedString(run.text)
            var intent: InlinePresentationIntent = []
            if run.style.contains(.bold) { intent.insert(.stronglyEmphasized) }
            if run.style.contains(.italic) { intent.insert(.emphasized) }
            if run.style.contains(.strikethrough) { intent.insert(.strikethrough) }

            switch run.kind {
            case .text, .lineBreak:
                break
            case .math:
                intent.insert(.code)
            case .code:
                intent.insert(.code)
                piece.backgroundColor = Color.secondary.opacity(0.14)
            case .link(let destination):
                piece.link = NoteLink.url(forMarkdownDestination: destination)
            case .wikiLink(let link):
                piece.link = NoteLink.wiki(link).url
                // `[[#Heading]]` points into this note, which is there.
                if !link.target.isEmpty, context.resolver.resolve(link) == nil {
                    piece.foregroundColor = Color.accentColor.opacity(0.55)
                }
            case .tag(let name):
                piece.foregroundColor = .purple
                piece.backgroundColor = Color.purple.opacity(0.12)
                piece.link = NoteLink.tag(name).url
            case .embed(let embed):
                // An embed the line can't show, as in a table cell, reads as a link to its file. A missing one
                // shows as the note writes it.
                if embed.remoteURL == nil, context.file(for: embed) == nil {
                    piece = AttributedString(embed.linkText)
                    piece.foregroundColor = Color.accentColor.opacity(0.55)
                }
                piece.link = context.linkURL(for: embed)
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
                .background {
                    if let id = item.blockID {
                        Color.clear.id(BlockAnchorID(id))
                    }
                }
            }
        }
        .padding(.leading, 4)
    }

    @ViewBuilder
    private func marker(for item: ListBlock.Item, number: Int) -> some View {
        if let isDone = item.isDone {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if list.isOrdered {
                    numberLabel(number)
                }
                TaskBoxView(isDone: isDone, label: taskLabel(item), toggle: item.line.flatMap { line in context.toggleTask.map { toggle in { toggle(line) } } })
            }
        } else if list.isOrdered {
            numberLabel(number)
        } else {
            Text("•").foregroundStyle(.secondary)
        }
    }

    /// The task's text, which tells VoiceOver which box is which.
    private func taskLabel(_ item: ListBlock.Item) -> String {
        let runs: [InlineRun] = switch item.blocks.first {
        case .paragraph(let runs), .anchored(_, .paragraph(let runs)): runs
        default: []
        }
        let text = runs.plainText.trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? "Task" : text
    }

    private func numberLabel(_ number: Int) -> some View {
        Text("\(number).").monospacedDigit().foregroundStyle(.secondary)
    }
}

/// A task's checkbox in reading view. A click toggles the task in the note, which saves itself as an edit does.
private struct TaskBoxView: View {
    let isDone: Bool
    let label: String
    /// Nil where the task can't be changed from here.
    let toggle: (() -> Void)?

    var body: some View {
        if let toggle {
            Button(action: toggle) { image }
                .buttonStyle(.plain)
                .help(isDone ? "Mark as not done" : "Mark as done")
                .accessibilityLabel(label)
                .accessibilityValue(isDone ? "Done" : "Not done")
                .accessibilityAddTraits(.isToggle)
        } else {
            image
                .accessibilityLabel(label)
                .accessibilityValue(isDone ? "Done" : "Not done")
        }
    }

    /// At least the 20-point square the HIG asks of a control, around a glyph that's smaller.
    private var image: some View {
        Image(systemName: isDone ? "checkmark.square.fill" : "square")
            .foregroundStyle(isDone ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
            .frame(minWidth: 20, minHeight: 20)
            .contentShape(.rect)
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
    @Environment(\.rendersStill) private var rendersStill

    var body: some View {
        Group {
            // A picture can't draw what's in a scroll view.
            if rendersStill {
                codeText
            } else {
                ScrollView(.horizontal) { codeText }
            }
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

    private var codeText: some View {
        Text(code)
            .font(.system(size: Typography.codeSize, design: .monospaced))
            .lineSpacing(3)
            .padding(14)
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
        .environment(\.inlineImageWidthLimit, Typography.readableWidth / 2)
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

    var body: some View {
        EmbedRouter(embed: embed, context: context)
    }
}
