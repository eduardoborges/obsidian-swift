import SwiftUI
import VaultKit

/// A base inside a note: `![[Guias.base#Pendentes]]`, or a ```base block. As in Obsidian, the base's toolbar sits
/// above the table, and the embed changes its base the way the base's own window does. A ```base block with nowhere to
/// write, as in an embedded note or on a canvas card, shows a compact header with the view's name and row count
/// instead.
struct BaseEmbedView: View {
    @State private var document: BaseDocument
    let vault: VaultModel
    @Environment(\.undoManager) private var undoManager
    @Environment(\.embedFillsFrame) private var fillsFrame
    /// The embed of a `.base` file, for its Open button and context menu. `nil` for a code block, which has no
    /// file to open.
    private let request: EmbedRequest?
    /// A code block's code as the note holds it now. `nil` for the embed of a file.
    private let code: String?
    /// Writes a code block's changes into the note. Reading view only has one after it appears, and hands over a new one
    /// when the block moves to another line.
    private let writer: CodeBlockWriter?

    init(request: EmbedRequest, vault: VaultModel) {
        _document = State(initialValue: BaseDocument(embedding: request.file, view: request.subpath, in: request.context.notePath, vault: vault))
        self.vault = vault
        self.request = request
        code = nil
        writer = nil
    }

    init(codeBlock yaml: String, in note: VaultItem, writer: CodeBlockWriter?, vault: VaultModel) {
        _document = State(initialValue: BaseDocument(codeBlock: yaml, in: note, writer: writer, vault: vault))
        self.vault = vault
        request = nil
        code = yaml
        self.writer = writer
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if document.canWriteBase {
                toolbar
            } else {
                header
            }
            ForEach(problems, id: \.self) { problem in
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 6)
            }
            if let editError = document.editError {
                Label(editError, systemImage: "exclamationmark.circle.fill")
                    .font(.callout)
                    .foregroundStyle(.red)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 6)
            }
            Divider()
            if fillsFrame {
                // On a canvas card the toolbar stays at the top and the rows scroll under it, as in Obsidian.
                ScrollView(.vertical) { content }
                    .frame(maxHeight: .infinity)
            } else {
                content
            }
        }
        .frame(maxWidth: .infinity, maxHeight: fillsFrame ? .infinity : nil, alignment: .topLeading)
        // Reading view makes its text selectable, which would take the clicks that edit a cell.
        .textSelection(.disabled)
        .clipShape(.rect(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.separator))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(accessibilityTitle)
        .columnResizeAlert(document: document)
        .task {
            #if DEBUG
            EditorDriver.track(document)
            #endif
            // Changes to the base and its notes go on the window's undo stack, alongside the note's own typing.
            document.undoManager = undoManager
            await document.load()
        }
        .onChange(of: undoManager) { _, undoManager in
            document.undoManager = undoManager
        }
        // A file changed on disk, in this app or another, which includes each save of the note around the embed.
        .onChange(of: vault.indexGeneration) {
            Task { await document.load() }
        }
        .onChange(of: code) { _, code in
            if let code { document.codeDidChange(code) }
        }
        .onChange(of: writer) {
            document.codeBlockWriter = writer
        }
        .onChange(of: document.editError) { _, message in
            if let message { AccessibilityNotification.Announcement(message).post() }
        }
        // When the note around the embed goes away, a cell left mid-edit (a picked date included) is saved, and so is a
        // formula left in its editor. Undo then forgets the embed's changes, since nothing shows them anymore.
        .onDisappear {
            document.commitEdit()
            document.close()
        }
    }

    private var toolbar: some View {
        BaseToolbar(document: document, vault: vault) {
            if let request {
                Button("Open") { open(request) }
                    .fixedSize()
                    .help("Open “\(request.file.url.lastPathComponent)”")
                    .accessibilityLabel("Open \(request.file.name)")
            }
        }
        // The bar's own size, as in the base's window, not reading view's text size.
        .font(nil)
        .contextMenu {
            if let request { EmbedFileMenu(request: request) }
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: BaseViewKind.symbol(for: document.currentView?.type ?? "table"))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            viewPicker
            Spacer(minLength: 8)
            if let table = document.table {
                Text(table.rows.count == 1 ? "1 result" : "\(table.rows.count) results")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            if let request {
                Button("Open") { open(request) }
                    .buttonStyle(.borderless)
                    .help("Open “\(request.file.url.lastPathComponent)”")
                    .accessibilityLabel("Open \(request.file.name)")
            }
        }
        .font(.callout)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .contextMenu {
            if let request { EmbedFileMenu(request: request) }
        }
    }

    /// The view's name, or a menu of the base's views when it has more than one. Picking one changes only this embed,
    /// as the name after `#` stays in the note. The toolbar's view menu does the same.
    @ViewBuilder private var viewPicker: some View {
        let views = document.base?.views.map(\.name) ?? []
        if views.count > 1 {
            @Bindable var document = document
            Picker("View", selection: $document.viewIndex) {
                ForEach(views.indices, id: \.self) { index in
                    Text(views[index]).tag(index)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .fixedSize()
            .help("Choose a View")
        } else {
            Text(views.first ?? title)
                .fontWeight(.semibold)
                .lineLimit(1)
        }
    }

    @ViewBuilder private var content: some View {
        if let loadError = document.loadError {
            Label(loadError, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
                .padding(12)
        } else if let table = document.table {
            BaseLayoutContent(table: table, document: document, vault: vault)
        } else {
            ProgressView()
                .controlSize(.small)
                .frame(maxWidth: .infinity)
                .padding(12)
        }
    }

    /// Opens the base on the view the embed shows, which its menu can change from the one the embed names.
    private func open(_ request: EmbedRequest) {
        vault.open(request.file, onView: document.shownViewName ?? request.subpath)
    }

    private var problems: [String] {
        guard let base = document.base else { return [] }
        // A map view, say, shows as a table, and the line says why, as in the base's own window.
        return (document.viewProblem.map { [$0] } ?? []) + (document.viewTypeNote.map { [$0] } ?? []) + base.problems
            + (document.table?.problems ?? [])
    }

    /// The base's name: its file, or the note around a code block.
    private var title: String {
        request?.file.name ?? "Base"
    }

    private var accessibilityTitle: String {
        ["Embedded base", request?.file.name, document.shownViewName.map { "view \($0)" }].compactMap(\.self).joined(separator: ", ")
    }
}

extension BaseEmbedView {
    /// What `![[X.base]]` shows, in reading view and in the editor. Without a vault to read the notes from, the
    /// embed stays a card. A new embed, in another note or naming another view, starts a new table.
    @ViewBuilder static func view(for request: EmbedRequest) -> some View {
        if let vault = request.context.vault {
            BaseEmbedView(request: request, vault: vault)
                .id([request.file.path, request.subpath ?? "", request.context.notePath])
        } else {
            EmbedCard(request: request)
        }
    }
}

extension BaseEmbedView {
    /// What a ```base block shows: the base its YAML describes, with the note around it, or the canvas whose card
    /// holds it, as `this`. When the block's text changes, the base loads again on the view it shows, so the toolbar's
    /// popover stays open when the toolbar writes into the block.
    @ViewBuilder static func view(forCodeBlock yaml: String, context: BlockContext) -> some View {
        if let vault = context.vault, let note = vault.tree.item(atPath: context.notePath) {
            BaseEmbedView(codeBlock: yaml, in: note, writer: context.codeBlockWriter, vault: vault)
                .id(note.path)
        } else {
            BaseYAMLBlock(yaml: yaml)
        }
    }
}

/// A ```base block's YAML, where there's no note around it to show the base for.
private struct BaseYAMLBlock: View {
    let yaml: String
    @Environment(\.typography) private var typography

    var body: some View {
        Text(yaml)
            .font(.system(size: typography.codeSize, design: .monospaced))
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 10))
    }
}
