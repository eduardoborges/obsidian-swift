import SwiftUI
import VaultKit

/// Obsidian's Outgoing links pane: the open note's links, the ones that resolve apart from the ones no file matches,
/// and its unlinked mentions, the other notes' names and aliases it writes as plain text. Everything follows the text
/// as you type, before it's saved.
struct OutgoingLinksPane: View {
    let vault: VaultModel

    var body: some View {
        if let note = vault.openNote {
            OutgoingLinksList(note: note, vault: vault)
                .id(note.item.path)
        } else {
            ContentUnavailableView("No Note Open", systemImage: "arrow.up.forward.square", description: Text("Open a note to see what it links to."))
        }
    }
}

/// A row the list can select, so the arrow keys move through the pane and Return opens the row.
private enum OutgoingRow: Hashable {
    case link(OutgoingLink)
    /// A note the open note names as plain text.
    case named(VaultItem)
    case mention(Mention, of: VaultItem)
}

private struct OutgoingLinksList: View {
    let note: NoteSession
    let vault: VaultModel
    @Environment(\.undoManager) private var undoManager
    @State private var found: Found?
    @State private var selection: OutgoingRow?
    @State private var showsResolved = true
    @State private var showsUnresolved = true
    @State private var showsUnlinked = true
    @State private var collapsedNotes: Set<String> = []

    /// What the pane shows and the text it was found in. A mention can become a link only while the note still holds
    /// that text, since its range is out of date after any edit.
    private struct Found {
        let text: String
        let links: [OutgoingLink]
        let unlinked: [UnlinkedMentionGroup]
    }

    private struct Refresh: Hashable {
        let text: String
        let generation: Int
    }

    var body: some View {
        let resolved = found?.links.filter { $0.file != nil } ?? []
        let unresolved = found?.links.filter { $0.file == nil } ?? []
        let unlinked = found?.unlinked ?? []

        List(selection: $selection) {
            if found == nil {
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity)
            } else {
                Section(isExpanded: $showsResolved) {
                    if resolved.isEmpty {
                        Text("This note links to no files.")
                            .foregroundStyle(.secondary)
                            .lineLimit(nil)
                    }
                    ForEach(resolved) { link in
                        OutgoingLinkRow(link: link) { open(.link(link)) }
                            .tag(OutgoingRow.link(link))
                    }
                } header: {
                    SectionHeader(title: "Links", count: resolved.count)
                }

                if !unresolved.isEmpty {
                    Section(isExpanded: $showsUnresolved) {
                        ForEach(unresolved) { link in
                            OutgoingLinkRow(link: link) { open(.link(link)) }
                                .tag(OutgoingRow.link(link))
                        }
                    } header: {
                        SectionHeader(title: "Unresolved Links", count: unresolved.count)
                    }
                }

                Section(isExpanded: $showsUnlinked) {
                    if unlinked.isEmpty {
                        Text("No other note's name shows up here as plain text.")
                            .foregroundStyle(.secondary)
                            .lineLimit(nil)
                    }
                    ForEach(unlinked) { group in
                        DisclosureGroup(isExpanded: expansion(of: group)) {
                            ForEach(group.mentions, id: \.range.location) { mention in
                                MentionRow(
                                    mention: mention, source: note.item, linkTarget: group.note, canLink: canLink,
                                    onLink: { link(mention, to: group.note) },
                                    action: { open(.mention(mention, of: group.note)) }
                                )
                                .tag(OutgoingRow.mention(mention, of: group.note))
                            }
                        } label: {
                            CountedLabel(title: group.note.name, systemImage: "doc.text", count: group.mentions.count)
                                .help(group.note.path)
                        }
                        .tag(OutgoingRow.named(group.note))
                    }
                } header: {
                    SectionHeader(title: "Unlinked Mentions", count: unlinked.reduce(0) { $0 + $1.mentions.count })
                }
            }
        }
        .listStyle(.sidebar)
        .contextMenu(forSelectionType: OutgoingRow.self) { rows in
            if let row = rows.first {
                menu(for: row)
            }
        } primaryAction: { rows in
            rows.first.map(open)
        }
        .focusedValue(\.openSelectedRow, selection.map { row in SelectedRowAction(row: row, title: title(for: row)) { open(row) } })
        .focusedValue(\.linkSelectedMention, linkSelection)
        .task(id: Refresh(text: note.text, generation: vault.indexGeneration)) {
            await find()
        }
    }

    private var canLink: Bool {
        found?.text == note.text
    }

    @ViewBuilder
    private func menu(for row: OutgoingRow) -> some View {
        Button(title(for: row)) { open(row) }
        switch row {
        case .link(let link):
            // Without a file or a note to create, the row's own action already shows the link.
            if link.file != nil || link.clickCreatesNote, let mention = link.mentions.first {
                Button("Show Link in Note") { vault.reveal(note.item, selecting: mention.range, line: mention.line) }
            }
        case .mention(let mention, let target):
            Button("Link Mention") { link(mention, to: target) }
                .disabled(!canLink)
        case .named:
            EmptyView()
        }
    }

    private func title(for row: OutgoingRow) -> String {
        switch row {
        case .link(let link):
            link.file.map { "Open “\($0.name)”" } ?? (link.clickCreatesNote ? "Create “\(link.target)”" : "Show Link in Note")
        case .named(let target): "Open “\(target.name)”"
        case .mention: "Show in Note"
        }
    }

    /// An unresolved link creates its note, the way a click on it in the note does. Its mentions in the note are one
    /// right-click away. One to a missing image or other file, which a click can't create, shows where it is.
    private func open(_ row: OutgoingRow) {
        switch row {
        case .link(let link):
            if let file = link.file {
                vault.reveal(file)
            } else if !link.clickCreatesNote {
                if let mention = link.mentions.first {
                    vault.reveal(note.item, selecting: mention.range, line: mention.line)
                }
            } else if link.mentions.first.map({ isMarkdownLink($0) }) == true {
                // A Markdown link's target is a path with its extension: `Rascunhos/Ideia.md`.
                let target = link.target.hasSuffix(".md") ? String(link.target.dropLast(3)) : link.target
                vault.follow(.wiki(WikiLink(target: target)), from: note.item.path)
            } else {
                vault.follow(.wiki(WikiLink(target: link.target)), from: note.item.path)
            }
        case .named(let target):
            vault.reveal(target)
        case .mention(let mention, _):
            vault.reveal(note.item, selecting: mention.range, line: mention.line)
        }
    }

    private func isMarkdownLink(_ mention: Mention) -> Bool {
        !mention.text.hasPrefix("[[") && !mention.text.hasPrefix("![[")
    }

    /// For the menu bar: links the selected mention while the list is current.
    private var linkSelection: SelectedRowAction? {
        guard canLink, let selection, case .mention(let mention, let target) = selection else { return nil }
        return SelectedRowAction(row: selection, title: "Link Mention") { link(mention, to: target) }
    }

    private func link(_ mention: Mention, to target: VaultItem) {
        vault.link(mention, in: note, to: target, undoManager: undoManager)
    }

    private func expansion(of group: UnlinkedMentionGroup) -> Binding<Bool> {
        Binding {
            !collapsedNotes.contains(group.id)
        } set: { isExpanded in
            if isExpanded {
                collapsedNotes.remove(group.id)
            } else {
                collapsedNotes.insert(group.id)
            }
        }
    }

    private func find() async {
        if found != nil {
            // Waits for a pause in typing.
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
        }
        let (text, path, resolver) = (note.text, note.item.path, vault.resolver)
        let candidates = await vault.unlinkedMentionCandidates()
        let result = await Task.detached(priority: .userInitiated) {
            Found(
                text: text,
                links: OutgoingLink.links(in: text, at: path, resolver: resolver),
                unlinked: UnlinkedMentions.find(in: text, at: path, candidates: candidates)
            )
        }.value
        guard !Task.isCancelled else { return }
        found = result
    }
}

extension OutgoingLink {
    /// Whether a click creates the note the link names: it matches no file, and it names a note rather than an
    /// image, a PDF or another kind of file a click can't create.
    var clickCreatesNote: Bool {
        guard file == nil else { return false }
        return FileFormat(pathExtension: (target as NSString).pathExtension).map { $0 == .markdown } ?? true
    }
}
