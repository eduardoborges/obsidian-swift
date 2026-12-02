import SwiftUI
import VaultKit

/// Obsidian's backlinks pane: the notes that link to the selected file, and the notes that name it without a link.
struct BacklinksInspector: View {
    let vault: VaultModel
    @State private var found: Found?
    @State private var selection: InspectorRow?
    @State private var showsLinked = true
    // Collapsed at first, as in Obsidian.
    @State private var showsUnlinked = false
    @State private var collapsedGroups: Set<String> = []
    /// Notes linked from here since `found` was found. Their other mentions' ranges are out of date until
    /// it is found again, so they can't be linked in the meantime.
    @State private var linkedSources: Set<String> = []

    /// Backlinks and the file they were found for, so a result for the file selected before isn't shown.
    private struct Found {
        let file: VaultItem
        let backlinks: Backlinks
    }

    private struct Refresh: Hashable {
        let path: String?
        let generation: Int
    }

    var body: some View {
        content
            // Runs again for another file, and whenever the index sees a note change.
            .task(id: Refresh(path: vault.selectedItem?.path, generation: vault.indexGeneration)) {
                await findBacklinks()
            }
            .onChange(of: vault.selectedItem?.path) {
                selection = nil
            }
    }

    @ViewBuilder
    private var content: some View {
        if let file = vault.selectedItem, file.kind != .folder {
            List(selection: $selection) {
                if let backlinks {
                    mentions(.linked, of: file, groups: backlinks.linked, isExpanded: $showsLinked)
                    if file.kind == .note {
                        mentions(.unlinked, of: file, groups: backlinks.unlinked, isExpanded: $showsUnlinked)
                    }
                } else {
                    ProgressView()
                        .controlSize(.small)
                        .frame(maxWidth: .infinity)
                }
            }
            .listStyle(.sidebar)
            .contextMenu(forSelectionType: InspectorRow.self) { rows in
                if let row = rows.first {
                    menu(for: row)
                }
            } primaryAction: { rows in
                rows.first.map(vault.open)
            }
            .focusedValue(\.openSelectedRow, openSelection)
            .focusedValue(\.linkSelectedMention, linkSelection)
        } else {
            ContentUnavailableView("No Note Selected", systemImage: "link", description: Text("Open a note to see what links to it."))
        }
    }

    /// `nil` until the backlinks of the selected file are found.
    private var backlinks: Backlinks? {
        guard let found, found.file.path == vault.selectedItem?.path else { return nil }
        return found.backlinks
    }

    private func mentions(
        _ kind: InspectorRow.Kind, of file: VaultItem, groups: [MentionGroup], isExpanded: Binding<Bool>
    ) -> some View {
        Section(isExpanded: isExpanded) {
            if groups.isEmpty {
                Text(kind == .linked ? "No notes link here." : "No other notes mention this name.")
                    .foregroundStyle(.secondary)
            }
            ForEach(groups) { group in
                // A canvas that shows the file only in a file card has no line to list, as in Obsidian.
                if group.mentions.isEmpty {
                    sourceLabel(group, kind)
                        .tag(InspectorRow.source(group.source, kind))
                } else {
                    DisclosureGroup(isExpanded: expansion(of: group, in: kind)) {
                        ForEach(group.mentions, id: \.self) { mention in
                            let row = InspectorRow.mention(mention, in: group.source, kind)
                            MentionRow(
                                mention: mention, source: group.source, linkTarget: kind == .unlinked ? file : nil,
                                canLink: !linkedSources.contains(group.source.path),
                                onLink: { link(mention, in: group.source) },
                                action: { vault.open(row) }
                            )
                            .tag(row)
                        }
                    } label: {
                        sourceLabel(group, kind)
                    }
                    .tag(InspectorRow.source(group.source, kind))
                }
            }
        } header: {
            SectionHeader(
                title: kind == .linked ? "Linked Mentions" : "Unlinked Mentions",
                count: groups.reduce(0) { $0 + $1.mentions.count }
            )
        }
    }

    private func sourceLabel(_ group: MentionGroup, _ kind: InspectorRow.Kind) -> some View {
        Button {
            vault.open(.source(group.source, kind))
        } label: {
            CountedLabel(
                title: group.source.name, systemImage: group.source.kind == .canvas ? "rectangle.3.group" : "doc.text",
                count: group.mentions.count
            )
        }
        .buttonStyle(.plain)
        .help("Open “\(group.source.name)”")
    }

    @ViewBuilder
    private func menu(for row: InspectorRow) -> some View {
        Button(row.openTitle) { vault.open(row) }
        if case .mention(let mention, let source, .unlinked) = row {
            Button("Link Mention") { link(mention, in: source) }
                .disabled(linkedSources.contains(source.path))
        }
    }

    /// For the menu bar: opens the selected row.
    private var openSelection: SelectedRowAction? {
        selection.map { row in
            SelectedRowAction(row: row, title: row.openTitle) { vault.open(row) }
        }
    }

    /// For the menu bar: links the selected row while it is an unlinked mention the list shows.
    private var linkSelection: SelectedRowAction? {
        guard let selection, case .mention(let mention, let source, .unlinked) = selection,
              !linkedSources.contains(source.path),
              backlinks?.unlinked.contains(where: { $0.source == source && $0.mentions.contains(mention) }) == true
        else { return nil }
        return SelectedRowAction(row: selection, title: "Link Mention") { link(mention, in: source) }
    }

    private func link(_ mention: Mention, in source: VaultItem) {
        guard let file = found?.file, vault.link(mention, in: source, to: file) else { return }
        linkedSources.insert(source.path)
    }

    private func expansion(of group: MentionGroup, in kind: InspectorRow.Kind) -> Binding<Bool> {
        let key = "\(kind)/\(group.id)"
        return Binding {
            !collapsedGroups.contains(key)
        } set: { isExpanded in
            if isExpanded {
                collapsedGroups.remove(key)
            } else {
                collapsedGroups.insert(key)
            }
        }
    }

    private func findBacklinks() async {
        guard let file = vault.selectedItem, file.kind != .folder else {
            found = nil
            return
        }
        // The index works on its own actor, off the main thread.
        let backlinks = await vault.index.backlinks(to: file, resolver: vault.resolver)
        guard !Task.isCancelled else { return }
        found = Found(file: file, backlinks: backlinks)
        linkedSources = []
    }
}

/// A row the list can select, so the arrow keys move through the inspector and Return opens the row.
private enum InspectorRow: Hashable {
    enum Kind: Hashable {
        case linked, unlinked
    }

    /// A note in Linked or Unlinked Mentions.
    case source(VaultItem, Kind)
    case mention(Mention, in: VaultItem, Kind)

    var openTitle: String {
        switch self {
        case .source(let source, _): "Open “\(source.name)”"
        case .mention(_, let source, _): "Show in “\(source.name)”"
        }
    }
}

private extension VaultModel {
    /// Opens the file a row stands for, with the mention selected when the row is one.
    func open(_ row: InspectorRow) {
        switch row {
        case .source(let source, _):
            reveal(source)
        case .mention(let mention, let source, _):
            reveal(source, at: mention)
        }
    }
}

/// Something the menu bar can do with the row selected in the backlinks inspector.
struct SelectedRowAction: Equatable {
    let row: AnyHashable
    let title: String
    let perform: () -> Void

    func callAsFunction() {
        perform()
    }

    // The menu bar updates only when the selection does.
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.row == rhs.row && lhs.title == rhs.title
    }
}

extension FocusedValues {
    /// Set while the backlinks inspector's list has focus and a row is selected.
    @Entry var openSelectedRow: SelectedRowAction?
    /// Set while the backlinks inspector's list has focus and an unlinked mention is selected.
    @Entry var linkSelectedMention: SelectedRowAction?
}

/// Menu bar commands for the row selected in the backlinks inspector: File › Open, and Edit › Link Mention.
struct BacklinksCommands: Commands {
    @FocusedValue(\.openSelectedRow) private var openSelectedRow
    @FocusedValue(\.linkSelectedMention) private var linkSelectedMention

    var body: some Commands {
        CommandGroup(after: .newItem) {
            // Return opens the row too, so this needs no shortcut.
            Button(openSelectedRow?.title ?? "Open Selected Mention") { openSelectedRow?() }
                .disabled(openSelectedRow == nil)
        }
        CommandGroup(after: .textEditing) {
            Button("Link Mention") { linkSelectedMention?() }
                .keyboardShortcut("l", modifiers: [.command, .option])
                .disabled(linkSelectedMention == nil)
        }
    }
}

/// A file the open note links to, or a target no file matches, dimmed.
struct OutgoingLinkRow: View {
    let link: OutgoingLink
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            CountedLabel(
                title: link.file?.name ?? link.target, systemImage: symbol, count: link.mentions.count,
                unit: "link", status: link.file == nil ? "unresolved" : nil
            )
            .foregroundStyle(link.file == nil ? .secondary : .primary)
        }
        .buttonStyle(.plain)
        .help(link.file.map { "Open “\($0.name)”" } ?? "No file matches “\(link.target)”. \(link.clickCreatesNote ? "Click to create the note." : "Click to show the link in this note.")")
    }

    private var symbol: String {
        switch link.file?.kind {
        case nil: "questionmark.square.dashed"
        case .note: "doc.text"
        case .base: "tablecells"
        case .canvas: "rectangle.3.group"
        case .folder: "folder"
        case .attachment: "paperclip"
        }
    }
}

/// A mention with the rest of its line, the mention itself in bold. An unlinked mention also gets a
/// Link button.
struct MentionRow: View {
    let mention: Mention
    let source: VaultItem
    let linkTarget: VaultItem?
    let canLink: Bool
    let onLink: () -> Void
    let action: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Button(action: action) {
                Text(context)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help("Show this in “\(source.name)”")

            if let linkTarget {
                Button("Link", action: onLink)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(!canLink)
                    .help("Turn “\(mention.text)” into a link to “\(linkTarget.name)”")
            }
        }
    }

    private var context: AttributedString {
        var match = AttributedString(mention.text)
        match.inlinePresentationIntent = .stronglyEmphasized
        match.foregroundColor = .primary
        return AttributedString(mention.before) + match + AttributedString(mention.after)
    }
}

struct CountedLabel: View {
    let title: String
    let systemImage: String
    let count: Int
    /// What VoiceOver says the count is of.
    var unit = "mention"
    /// Read after the title, since VoiceOver doesn't read the symbol.
    var status: String?

    var body: some View {
        HStack {
            Label(title, systemImage: systemImage)
                .lineLimit(1)
            Spacer()
            // A canvas listed for a file card has no mentions to count, and Obsidian shows no number for it.
            if count > 0 {
                Text(count, format: .number)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(status.map { "\(title), \($0)" } ?? title)
        .accessibilityValue(count == 1 ? "1 \(unit)" : "\(count) \(unit)s")
    }
}

struct SectionHeader: View {
    let title: String
    let count: Int

    var body: some View {
        HStack(spacing: 6) {
            Text(title)
            Text(count, format: .number)
                .monospacedDigit()
                .foregroundStyle(.tertiary)
        }
        .accessibilityElement(children: .combine)
    }
}
