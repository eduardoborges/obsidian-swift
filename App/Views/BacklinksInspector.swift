import SwiftUI
import VaultKit

/// Obsidian's backlinks and outgoing links panes in one inspector: the notes that link to the selected
/// file, the notes that name it without a link, and the links in the open note.
struct BacklinksInspector: View {
    let vault: VaultModel
    @State private var found: Found?
    @State private var showsLinked = true
    // Collapsed at first, as in Obsidian.
    @State private var showsUnlinked = false
    @State private var showsOutgoing = true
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
    }

    @ViewBuilder
    private var content: some View {
        if let file = vault.selectedItem, file.kind != .folder {
            List {
                if let found, found.file.path == file.path {
                    mentions("Linked Mentions", groups: found.backlinks.linked, isExpanded: $showsLinked, empty: "No notes link here.")
                    if file.kind == .note {
                        mentions(
                            "Unlinked Mentions", groups: found.backlinks.unlinked, isExpanded: $showsUnlinked,
                            empty: "No other notes mention this name.", linkingTo: file
                        )
                    }
                } else {
                    ProgressView()
                        .controlSize(.small)
                        .frame(maxWidth: .infinity)
                }
                if let note = vault.openNote, note.item.path == file.path {
                    OutgoingLinksSection(note: note, vault: vault, isExpanded: $showsOutgoing)
                }
            }
            .listStyle(.sidebar)
        } else {
            ContentUnavailableView("No Note Selected", systemImage: "link", description: Text("Open a note to see what links to it."))
        }
    }

    /// `linkingTo` gives each mention a Link button that links it to that file.
    private func mentions(
        _ title: String, groups: [MentionGroup], isExpanded: Binding<Bool>, empty: String, linkingTo target: VaultItem? = nil
    ) -> some View {
        Section(isExpanded: isExpanded) {
            if groups.isEmpty {
                Text(empty)
                    .foregroundStyle(.secondary)
            }
            ForEach(groups) { group in
                DisclosureGroup(isExpanded: expansion(of: group, in: title)) {
                    ForEach(group.mentions, id: \.range.location) { mention in
                        MentionRow(
                            mention: mention, source: group.source, linkTarget: target,
                            canLink: !linkedSources.contains(group.source.path),
                            onLink: {
                                if let target, vault.link(mention, in: group.source, to: target) {
                                    linkedSources.insert(group.source.path)
                                }
                            }
                        ) {
                            vault.reveal(group.source, selecting: mention.range, line: mention.line)
                        }
                    }
                } label: {
                    Button {
                        vault.reveal(group.source)
                    } label: {
                        CountedLabel(title: group.source.name, systemImage: "doc.text", count: group.mentions.count)
                    }
                    .buttonStyle(.plain)
                    .help("Open “\(group.source.name)”")
                }
            }
        } header: {
            SectionHeader(title: title, count: groups.reduce(0) { $0 + $1.mentions.count })
        }
    }

    private func expansion(of group: MentionGroup, in section: String) -> Binding<Bool> {
        let key = "\(section)/\(group.id)"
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

/// The open note's links, one row per file. They follow the text as you type, before it is saved.
private struct OutgoingLinksSection: View {
    let note: NoteSession
    let vault: VaultModel
    @Binding var isExpanded: Bool
    @State private var links: [OutgoingLink] = []
    @State private var linksPath: String?

    private struct Refresh: Hashable {
        let text: String
        let generation: Int
    }

    var body: some View {
        Section(isExpanded: $isExpanded) {
            if links.isEmpty, linksPath == note.item.path {
                Text("This note has no links.")
                    .foregroundStyle(.secondary)
            }
            ForEach(links) { link in
                OutgoingLinkRow(link: link) {
                    if let file = link.file {
                        vault.reveal(file)
                    } else if let mention = link.mentions.first {
                        // Nothing to open, so show where the link is.
                        vault.reveal(note.item, selecting: mention.range, line: mention.line)
                    }
                }
            }
        } header: {
            SectionHeader(title: "Outgoing Links", count: links.count)
                // The header shows even while the section is folded, so the links stay current.
                .task(id: Refresh(text: note.text, generation: vault.indexGeneration)) {
                    await findLinks()
                }
        }
    }

    private func findLinks() async {
        let path = note.item.path
        if linksPath == path {
            // Waits for a pause in typing.
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
        }
        let (text, resolver) = (note.text, vault.resolver)
        let found = await Task.detached(priority: .userInitiated) {
            OutgoingLink.links(in: text, at: path, resolver: resolver)
        }.value
        guard !Task.isCancelled else { return }
        links = found
        linksPath = path
    }
}

private struct OutgoingLinkRow: View {
    let link: OutgoingLink
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            CountedLabel(title: link.file?.name ?? link.target, systemImage: symbol, count: link.mentions.count)
                .foregroundStyle(link.file == nil ? .secondary : .primary)
        }
        .buttonStyle(.plain)
        .help(link.file.map { "Open “\($0.name)”" } ?? "No file matches “\(link.target)”. Click to show the link in this note.")
    }

    private var symbol: String {
        switch link.file?.kind {
        case nil: "questionmark.square.dashed"
        case .note: "doc.text"
        case .base: "tablecells"
        case .folder: "folder"
        case .attachment: "paperclip"
        }
    }
}

/// A mention with the rest of its line, the mention itself in bold. An unlinked mention also gets a
/// Link button.
private struct MentionRow: View {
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
        .contextMenu {
            Button("Show in “\(source.name)”", action: action)
            if linkTarget != nil {
                Button("Link Mention", action: onLink)
                    .disabled(!canLink)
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

private struct CountedLabel: View {
    let title: String
    let systemImage: String
    let count: Int

    var body: some View {
        HStack {
            Label(title, systemImage: systemImage)
                .lineLimit(1)
            Spacer()
            Text(count, format: .number)
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

private struct SectionHeader: View {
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
