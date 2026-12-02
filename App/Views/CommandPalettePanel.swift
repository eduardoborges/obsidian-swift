import AppKit
import SwiftUI
import VaultKit

/// The command palette (⌘P), which floats over the window like Quick Open. Its field finds a menu bar command from a
/// few letters of its place in the menus, such as `Format › Bold`, and runs it. Up and Down move through the list,
/// Return runs the selected command, and Escape or a click outside closes the panel. With nothing typed, recently run
/// commands come first. A command that can't run for the view that had the keyboard shows dimmed, after the others.
struct CommandPalettePanel: View {
    let palette: CommandPalette

    static let rowHeight: CGFloat = 36
    static let visibleRows = 10
    private static let cornerRadius: CGFloat = 22
    private static let listPadding: CGFloat = 6

    var body: some View {
        ZStack(alignment: .top) {
            // A click outside the panel closes it.
            Color.clear
                .contentShape(.rect)
                .ignoresSafeArea()
                .onTapGesture { palette.close() }
                .accessibilityHidden(true)
            panel
                .padding(.top, 40)
                .padding(.horizontal)
        }
        // Tells VoiceOver what the list holds once typing pauses.
        .task(id: palette.query) {
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            announceResults()
        }
    }

    private var panel: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "command")
                    .font(.title2)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                QuickOpenField(
                    onChange: { palette.query = $0 },
                    onMove: move(by:),
                    onSubmit: palette.runSelection,
                    onCancel: palette.close,
                    placeholder: "Find a command",
                    label: "Command Palette",
                    help: "Return runs the selected command.",
                    identifier: CommandPalette.fieldIdentifier
                )
            }
            .padding(.horizontal, 16)
            .frame(height: 52)

            Divider()
            if palette.matches.isEmpty {
                Text(palette.commands.isEmpty ? "The menu bar has no commands." : "No commands match.")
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

    /// A row as the list shows it. Its id is the command's index, so a row keeps its identity only while it shows the
    /// same command.
    private struct Row: Identifiable {
        let id: Int
        let position: Int
        let command: CommandPalette.Command
        let highlights: [Int]
        let isSelected: Bool
    }

    private var rows: [Row] {
        palette.matches.enumerated().map { position, match in
            Row(
                id: match.index, position: position, command: palette.commands[match.index], highlights: match.highlights,
                isSelected: position == palette.selection
            )
        }
    }

    private var results: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(rows) { row in
                        Button {
                            palette.run(matchAt: row.position)
                        } label: {
                            CommandRowView(
                                command: row.command, highlights: row.highlights, isSelected: row.isSelected,
                                cornerRadius: Self.cornerRadius - Self.listPadding
                            )
                        }
                        .buttonStyle(.plain)
                        // The arrows move through the rows while the caret stays in the field.
                        .focusable(false)
                        .id(row.id)
                        .accessibilityLabel(accessibilityLabel(for: row.command))
                        .accessibilityAddTraits(row.isSelected ? .isSelected : [])
                    }
                }
                .padding(Self.listPadding)
            }
            .frame(height: CGFloat(min(palette.matches.count, Self.visibleRows)) * Self.rowHeight + 2 * Self.listPadding)
            .onChange(of: palette.selection) { _, selection in
                if let selection, palette.matches.indices.contains(selection) {
                    proxy.scrollTo(palette.matches[selection].index)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Commands")
    }

    /// `offset` can be `.min` or `.max`, to go to the first or last row.
    private func move(by offset: Int) {
        let step = offset == .min || offset == .max ? offset : (abs(offset) > 1 ? offset.signum() * Self.visibleRows : offset)
        palette.moveSelection(by: step)
        if let selection = palette.selection {
            // The caret stays in the field, so VoiceOver wouldn't read the row on its own.
            AccessibilityNotification.Announcement(accessibilityLabel(for: palette.commands[palette.matches[selection].index])).post()
        }
    }

    private func announceResults() {
        let count = palette.matches.count
        var message = count == 1 ? "1 command" : "\(count) commands"
        if let selection = palette.selection {
            message += ". \(accessibilityLabel(for: palette.commands[palette.matches[selection].index]))"
        }
        AccessibilityNotification.Announcement(message).post()
    }

    private func accessibilityLabel(for command: CommandPalette.Command) -> String {
        command.path.joined(separator: ", ") + (command.shortcut.isEmpty ? "" : ", \(command.shortcut)") + (command.isEnabled ? "" : ", dimmed")
    }
}

private struct CommandRowView: View {
    let command: CommandPalette.Command
    let highlights: [Int]
    let isSelected: Bool
    let cornerRadius: CGFloat

    var body: some View {
        HStack(spacing: 10) {
            Text(title)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 8)
            if !command.shortcut.isEmpty {
                Text(command.shortcut)
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(isSelected ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
            }
        }
        .padding(.horizontal, 12)
        .frame(height: CommandPalettePanel.rowHeight)
        .foregroundStyle(isSelected ? Color(nsColor: .alternateSelectedControlTextColor) : .primary)
        .opacity(command.isEnabled ? 1 : 0.45)
        .background(
            isSelected ? Color(nsColor: .selectedContentBackgroundColor) : .clear,
            in: .rect(cornerRadius: cornerRadius)
        )
        .contentShape(.rect)
    }

    /// The path with the letters the query matched in bold, and the menus before the item's own title dimmed.
    private var title: AttributedString {
        let marked = Set(highlights)
        let ownTitleStart = command.title.count - (command.path.last?.count ?? 0)
        var title = AttributedString()
        for (offset, character) in command.title.enumerated() {
            var part = AttributedString(String(character))
            if marked.contains(offset) {
                part.inlinePresentationIntent = .stronglyEmphasized
            }
            if offset < ownTitleStart, !isSelected {
                part.foregroundColor = .secondary
            }
            title += part
        }
        return title
    }
}
