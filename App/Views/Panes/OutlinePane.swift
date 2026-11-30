import SwiftUI
import VaultKit

/// Obsidian's Outline pane: the open note's headings, indented under the ones they sit in, with the one the caret is
/// under marked. Picking a heading scrolls the note there, and dragging one moves its whole section.
struct OutlinePane: View {
    let vault: VaultModel

    var body: some View {
        if let note = vault.openNote {
            OutlineList(note: note, vault: vault)
                .id(note.item.path)
        } else {
            ContentUnavailableView("No Note Open", systemImage: "list.bullet.indent", description: Text("Open a note to see its headings."))
        }
    }
}

private struct OutlineList: View {
    let note: NoteSession
    let vault: VaultModel
    @Environment(\.undoManager) private var undoManager
    @State private var outline: OutlineSnapshot?
    /// Where the caret is in the editor showing the note, in UTF-16 units.
    @State private var caret: Int?
    @State private var selection: OutlineHeading.ID?
    /// Where a move took the selected heading. The selection follows it there without scrolling the note.
    @State private var followedSelection: OutlineHeading.ID?

    var body: some View {
        let headings = outline?.headings ?? []
        let current = caret.flatMap { NoteOutline.headingIndex(at: $0, in: headings) }

        List(selection: $selection) {
            ForEach(Array(headings.enumerated()), id: \.element.id) { index, heading in
                OutlineRow(heading: heading, isCurrent: index == current)
                    .tag(heading.id)
            }
            .onMove { source, destination in
                if let index = source.first {
                    move(index, before: destination)
                }
            }
        }
        .listStyle(.sidebar)
        .overlay {
            if let outline, outline.headings.isEmpty {
                ContentUnavailableView("No Headings", systemImage: "list.bullet.indent", description: Text("Start a line with # to add a heading."))
            }
        }
        // A heading picked with a click or the arrow keys scrolls the note, and the keyboard stays here.
        .onChange(of: selection) {
            guard selection != followedSelection else {
                followedSelection = nil
                return
            }
            if let heading = selected {
                vault.show(heading, takingFocus: false)
            }
        }
        .contextMenu(forSelectionType: OutlineHeading.ID.self) { ids in
            if let heading = ids.first.flatMap(heading(withID:)) {
                Button("Go to Heading") { vault.show(heading, takingFocus: true) }
                Divider()
                Button("Move Section Up") { move(heading, up: true) }
                    .disabled(destination(for: heading, up: true) == nil)
                Button("Move Section Down") { move(heading, up: false) }
                    .disabled(destination(for: heading, up: false) == nil)
            }
        } primaryAction: { ids in
            // Return or a double-click goes on into the note.
            if let heading = ids.first.flatMap(heading(withID:)) {
                vault.show(heading, takingFocus: true)
            }
        }
        .focusedValue(\.openSelectedRow, selected.map { heading in
            SelectedRowAction(row: heading.id, title: "Go to “\(heading.text)”") {
                if let heading = selected { vault.show(heading, takingFocus: true) }
            }
        })
        .focusedValue(\.moveSectionUp, moveAction(up: true))
        .focusedValue(\.moveSectionDown, moveAction(up: false))
        .task(id: note.text) {
            await readOutline()
        }
        .onAppear(perform: readCaretFromKeyWindow)
        .onReceive(NotificationCenter.default.publisher(for: NSTextView.didChangeSelectionNotification)) { notification in
            guard let textView = notification.object as? NSTextView, isNoteEditor(textView) else { return }
            caret = textView.selectedRange().location
        }
    }

    private var selected: OutlineHeading? {
        selection.flatMap(heading(withID:))
    }

    private func heading(withID id: OutlineHeading.ID) -> OutlineHeading? {
        outline?.headings.first { $0.id == id }
    }

    /// Parses the note again after a pause in typing. A long note takes a couple of milliseconds.
    private func readOutline() async {
        if outline != nil {
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
        }
        let text = note.text
        outline = OutlineSnapshot(text: text, headings: NoteOutline.headings(in: text))
    }

    /// Whether `textView` is the editor showing this note, rather than a field in the window.
    private func isNoteEditor(_ textView: NSTextView) -> Bool {
        guard let editor = note.editor else { return false }
        return textView.delegate.map { $0 === editor } ?? false
    }

    /// The caret before it first moves, as when the pane opens over a note already being edited.
    private func readCaretFromKeyWindow() {
        if let textView = NSApp.keyWindow?.firstResponder as? NSTextView, isNoteEditor(textView) {
            caret = textView.selectedRange().location
        }
    }

    private func destination(for heading: OutlineHeading, up: Bool) -> Int? {
        guard let headings = outline?.headings, let index = headings.firstIndex(of: heading) else { return nil }
        return NoteOutline.destination(movingSectionOf: index, up: up, in: headings)
    }

    private func move(_ heading: OutlineHeading, up: Bool) {
        guard let index = outline?.headings.firstIndex(of: heading),
              let destination = destination(for: heading, up: up) else { return }
        move(index, before: destination)
    }

    private func move(_ index: Int, before destination: Int) {
        guard let outline,
              let move = vault.moveSection(index, before: destination, in: outline, undoManager: undoManager) else { return }
        // The new outline right away, so the selection names its heading in it and the next move doesn't wait.
        self.outline = OutlineSnapshot(text: note.text, headings: NoteOutline.headings(in: note.text))
        if let selection, case let moved = move.location(after: selection), moved != selection {
            followedSelection = moved
            self.selection = moved
        }
    }

    /// For the menu bar, while a heading whose section can move that way is selected. The menu can keep an
    /// action from before the last move, so it moves the heading selected when it runs.
    private func moveAction(up: Bool) -> SelectedRowAction? {
        guard let heading = selected, destination(for: heading, up: up) != nil else { return nil }
        return SelectedRowAction(row: heading.id, title: up ? "Move Section Up" : "Move Section Down") {
            if let heading = selected { move(heading, up: up) }
        }
    }
}

private struct OutlineRow: View {
    let heading: OutlineHeading
    let isCurrent: Bool

    var body: some View {
        HStack(spacing: 6) {
            Capsule()
                .fill(.tint)
                .frame(width: 3, height: 14)
                .opacity(isCurrent ? 1 : 0)
            Text(title)
                .fontWeight(isCurrent ? .semibold : .regular)
                .lineLimit(2)
        }
        .padding(.leading, CGFloat(heading.depth) * 14)
        .help("Go to “\(title)”. Drag to move its section.")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(isCurrent ? "Heading level \(heading.level), current section" : "Heading level \(heading.level)")
    }

    private var title: String {
        heading.text.isEmpty ? "Untitled Heading" : heading.text
    }
}

extension FocusedValues {
    /// Set while the outline has a heading selected whose section can move up.
    @Entry var moveSectionUp: SelectedRowAction?
    /// Set while the outline has a heading selected whose section can move down.
    @Entry var moveSectionDown: SelectedRowAction?
}
