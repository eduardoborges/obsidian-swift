import AppKit
import SwiftUI
import VaultKit

/// Obsidian's quick switcher, like Xcode's Open Quickly: a field floating over the window that finds a file
/// from a few letters of its name, folders or aliases and opens it, or creates the note named.
struct QuickOpenPanel: View {
    let vault: VaultModel
    @State private var query = ""
    @State private var catalog: QuickOpenCatalog?
    @State private var rows: [QuickOpenRow] = []
    @State private var selection: QuickOpenRow.ID?
    /// Read once, since the vault's settings sit on disk and the open file can't change while the panel is up.
    @State private var newNoteFolder = ""

    private static let limit = 100
    static let rowHeight: CGFloat = 44
    static let visibleRows = 8
    private static let cornerRadius: CGFloat = 22
    private static let listPadding: CGFloat = 6
    /// Concentric with the panel's corners, as the row at the bottom sits close to one.
    static let rowCornerRadius = cornerRadius - listPadding

    var body: some View {
        ZStack(alignment: .top) {
            // A click outside the panel closes it.
            Color.clear
                .contentShape(.rect)
                .ignoresSafeArea()
                .onTapGesture(perform: close)
                .accessibilityHidden(true)
            panel
                .padding(.top, 40)
                .padding(.horizontal)
        }
        .onAppear {
            newNoteFolder = vault.newNoteFolder
            catalog = QuickOpenCatalog(files: vault.tree.allFiles, excluded: vault.config.excludedFiles)
            updateRows(keepingSelection: false)
        }
        // Runs again when files change. Aliases come from the index, which may still be reading notes.
        .task(id: vault.indexGeneration) {
            let files = vault.tree.allFiles
            let aliases = await vault.index.aliases
            let excluded = vault.config.excludedFiles
            let updated = await Task.detached { QuickOpenCatalog(files: files, aliases: aliases, excluded: excluded) }.value
            guard !Task.isCancelled else { return }
            catalog = updated
            updateRows(keepingSelection: true)
        }
        // Tells VoiceOver what the list holds once typing pauses.
        .task(id: query) {
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            announceResults()
        }
    }

    private var panel: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.title2)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                QuickOpenField(
                    onChange: { text in
                        query = text
                        updateRows(keepingSelection: false)
                    },
                    onMove: moveSelection(by:),
                    onSubmit: { open(selectedRow) },
                    onCreate: createNoteNamedInQuery,
                    onCancel: close
                )
            }
            .padding(.horizontal, 16)
            .frame(height: 52)

            Divider()
            if rows.isEmpty {
                Text(emptyMessage)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: Self.rowHeight)
                    .padding(Self.listPadding)
            } else {
                results
            }
        }
        .frame(maxWidth: 600)
        .glassEffect(.regular, in: .rect(cornerRadius: Self.cornerRadius))
        // Clicks between the rows stay in the panel instead of closing it.
        .contentShape(.rect(cornerRadius: Self.cornerRadius))
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }

    private var results: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(rows) { row in
                        Button {
                            open(row)
                        } label: {
                            QuickOpenRowView(row: row, location: location(of: row), isSelected: row.id == selection)
                        }
                        .buttonStyle(.plain)
                        // The arrows move through the rows while the caret stays in the field.
                        .focusable(false)
                        .id(row.id)
                        .help(help(for: row))
                        .accessibilityLabel(accessibilityLabel(for: row))
                        .accessibilityAddTraits(row.id == selection ? .isSelected : [])
                    }
                }
                .padding(Self.listPadding)
            }
            .frame(height: CGFloat(min(rows.count, Self.visibleRows)) * Self.rowHeight + 2 * Self.listPadding)
            .onChange(of: selection) { _, selection in
                if let selection {
                    proxy.scrollTo(selection)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Results")
    }

    private var selectedRow: QuickOpenRow? {
        rows.first { $0.id == selection }
    }

    private var emptyMessage: String {
        guard !query.allSatisfy(\.isWhitespace) else { return "This vault has no files yet." }
        do {
            _ = try NewNoteName(query)
            return "No files match."
        } catch {
            return "No files match. \(error.localizedDescription)"
        }
    }

    /// Ranks the files again, for a new query or after the vault changes. A new query selects the best match.
    private func updateRows(keepingSelection: Bool) {
        guard let catalog else { return }
        // The open file stays first, as in Obsidian, so Down and Return go back to the one before it.
        rows = catalog.rows(for: query, recent: vault.recentFiles.paths, limit: Self.limit)
        if !keepingSelection || selectedRow == nil {
            selection = rows.first?.id
        }
    }

    /// `offset` can be `.min` or `.max`, to go to the first or last row.
    private func moveSelection(by offset: Int) {
        guard !rows.isEmpty else { return }
        let current = rows.firstIndex { $0.id == selection } ?? 0
        let step = min(max(offset, -rows.count), rows.count)
        let row = rows[min(max(current + step, 0), rows.count - 1)]
        selection = row.id
        // The caret stays in the field, so VoiceOver wouldn't read the row on its own.
        AccessibilityNotification.Announcement(accessibilityLabel(for: row)).post()
    }

    private func announceResults() {
        let files = rows.count { if case .file = $0 { true } else { false } }
        var message = files == 1 ? "1 file" : "\(files) files"
        if let selectedRow {
            message += ". \(accessibilityLabel(for: selectedRow))"
        }
        AccessibilityNotification.Announcement(message).post()
    }

    private func open(_ row: QuickOpenRow?) {
        guard let row else {
            NSSound.beep()
            return
        }
        close()
        switch row {
        case .file(let file): vault.openFromQuickOpen(file.item)
        case .create(let name): vault.createNote(named: name)
        }
    }

    /// Creates a note with the name typed even when files match it, or opens the note already at its path.
    private func createNoteNamedInQuery() {
        guard let name = try? NewNoteName(query) else {
            NSSound.beep()
            return
        }
        close()
        vault.createNote(named: name)
    }

    private func close() {
        vault.isShowingQuickOpen = false
    }

    /// The folder a row's file is in, or the one a new note would go in, as `Projetos › Ideias`.
    private func location(of row: QuickOpenRow) -> String {
        let folder: String = switch row {
        case .file(let file): file.item.path.split(separator: "/").dropLast().joined(separator: "/")
        case .create(let name): name.components.count > 1 ? name.components.dropLast().joined(separator: "/") : newNoteFolder
        }
        guard !folder.isEmpty else { return vault.root?.lastPathComponent ?? "" }
        return folder.split(separator: "/").joined(separator: " › ")
    }

    private func help(for row: QuickOpenRow) -> String {
        switch row {
        case .file(let file): "Open “\(file.item.path)”"
        case .create(let name): "Create “\(name.path(in: newNoteFolder))”"
        }
    }

    private func accessibilityLabel(for row: QuickOpenRow) -> String {
        switch row {
        case .file(let file):
            let kind = switch file.item.kind {
            case .note: "note"
            case .base: "base"
            case .canvas: "canvas"
            case .folder: "folder"
            case .attachment: "file"
            }
            // The row's dimming says this too, which VoiceOver can't see.
            let excluded = file.isExcluded ? ", excluded" : ""
            if let alias = file.alias {
                return "\(alias), alias of \(kind) \(file.item.name), in \(location(of: row))\(excluded)"
            }
            return "\(file.item.name), \(kind), in \(location(of: row))\(excluded)"
        case .create(let name):
            return "Create note \(name.name) in \(location(of: row))"
        }
    }
}

private struct QuickOpenRowView: View {
    let row: QuickOpenRow
    let location: String
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(isSelected ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .lineLimit(1)
                    // Excluded files are less noticeable, as in Obsidian.
                    .foregroundStyle(isExcluded && !isSelected ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .frame(height: QuickOpenPanel.rowHeight)
        .foregroundStyle(isSelected ? Color(nsColor: .alternateSelectedControlTextColor) : .primary)
        .background(
            isSelected ? Color(nsColor: .selectedContentBackgroundColor) : .clear,
            in: .rect(cornerRadius: QuickOpenPanel.rowCornerRadius)
        )
        .contentShape(.rect)
    }

    private var isExcluded: Bool {
        if case .file(let file) = row { file.isExcluded } else { false }
    }

    private var symbol: String {
        switch row {
        case .file(let file): file.item.symbolName
        case .create: "doc.badge.plus"
        }
    }

    /// The name with the letters the query matched in bold.
    private var title: AttributedString {
        switch row {
        case .file(let file):
            let highlights = Set(file.highlights)
            var title = AttributedString()
            for (offset, character) in file.title.enumerated() {
                var part = AttributedString(String(character))
                if highlights.contains(offset) {
                    part.inlinePresentationIntent = .stronglyEmphasized
                }
                title += part
            }
            return title
        case .create(let name):
            return AttributedString("Create “\(name.name)”")
        }
    }

    private var subtitle: String {
        switch row {
        case .file(let file): file.alias == nil ? location : "Alias of “\(file.item.name)” in \(location)"
        case .create: "New note in \(location)"
        }
    }
}

/// The text field of Quick Open and the command palette. It's AppKit's because its delegate sees Up, Down, Return and
/// Escape before the field editor acts on them, so the arrows move through the list while the caret stays in the field.
struct QuickOpenField: NSViewRepresentable {
    /// The field owns its text, so a composition in progress is never written over.
    let onChange: (String) -> Void
    /// By how many rows: one for the arrows, a screenful for Page Up and Page Down, all of them for Home and End.
    let onMove: (Int) -> Void
    let onSubmit: () -> Void
    /// Shift-Return. Without it, Shift-Return does what Return does.
    var onCreate: (() -> Void)?
    let onCancel: () -> Void
    var placeholder = "Find a file or name a new note"
    var label = "Quick Open"
    var help = "Return opens the selected file. Shift-Return creates a note with the name typed."
    var identifier: NSUserInterfaceItemIdentifier?

    func makeNSView(context: Context) -> FocusingTextField {
        let field = FocusingTextField()
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .preferredFont(forTextStyle: .title2)
        field.placeholderString = placeholder
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.delegate = context.coordinator
        field.identifier = identifier
        field.setAccessibilityLabel(label)
        field.toolTip = help
        field.setAccessibilityHelp(help)
        return field
    }

    func updateNSView(_ field: FocusingTextField, context: Context) {
        context.coordinator.parent = self
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: QuickOpenField

        init(parent: QuickOpenField) {
            self.parent = parent
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            parent.onChange(field.stringValue)
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.moveUp(_:)): parent.onMove(-1)
            case #selector(NSResponder.moveDown(_:)): parent.onMove(1)
            case #selector(NSResponder.scrollPageUp(_:)): parent.onMove(-QuickOpenPanel.visibleRows)
            case #selector(NSResponder.scrollPageDown(_:)): parent.onMove(QuickOpenPanel.visibleRows)
            case #selector(NSResponder.scrollToBeginningOfDocument(_:)): parent.onMove(.min)
            case #selector(NSResponder.scrollToEndOfDocument(_:)): parent.onMove(.max)
            // Shift-Return sends the same command as Return, so only the key event tells them apart.
            case #selector(NSResponder.insertNewline(_:)) where NSApp.currentEvent?.modifierFlags.contains(.shift) == true:
                (parent.onCreate ?? parent.onSubmit)()
            case #selector(NSResponder.insertNewline(_:)): parent.onSubmit()
            case #selector(NSResponder.cancelOperation(_:)): parent.onCancel()
            // Tab would move the keyboard out of the panel and leave it open.
            case #selector(NSResponder.insertTab(_:)), #selector(NSResponder.insertBacktab(_:)): break
            default: return false
            }
            return true
        }
    }
}

/// Takes the keyboard once it's in a window. When it leaves, it hands the keyboard back to whatever had it
/// before: the note's editor, the sidebar, a search field.
final class FocusingTextField: NSTextField {
    private weak var previousResponder: NSResponder?
    private var hasTakenFocus = false

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window, !hasTakenFocus else { return }
        hasTakenFocus = true
        // A field editor is shared by every text field, so the one it was editing is what comes back.
        if let fieldEditor = window.firstResponder as? NSTextView, fieldEditor.isFieldEditor {
            previousResponder = fieldEditor.delegate as? NSResponder
        } else if window.firstResponder !== window {
            previousResponder = window.firstResponder
        }
        // SwiftUI is still placing the panel.
        DispatchQueue.main.async { [weak self] in
            guard let self, let window = self.window else { return }
            window.makeFirstResponder(self)
        }
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        guard newWindow == nil, let window, let responder = previousResponder else { return }
        // After SwiftUI has removed the panel, and only if nothing else took the keyboard meanwhile, like the
        // editor of a note the panel opened. The editor of the note it switched away from has left the window.
        DispatchQueue.main.async { [weak window, weak responder] in
            guard let window, let responder, window.firstResponder === window else { return }
            if let view = responder as? NSView, view.window !== window { return }
            window.makeFirstResponder(responder)
        }
    }
}
