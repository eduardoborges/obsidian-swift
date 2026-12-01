import SwiftUI

/// Reading view's find bar, over the note. Return goes to the next match, Shift-Return to the one before, and Esc
/// closes the bar.
struct ReadingFindBar: View {
    @Bindable var finder: ReadingFinder
    @FocusState private var isFocused: Bool
    @State private var selection: TextSelection?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                TextField("Find in Note", text: $finder.query, selection: $selection, prompt: Text("Find in Note"))
                    .textFieldStyle(.roundedBorder)
                    .frame(minWidth: 120, maxWidth: 260)
                    .focused($isFocused)
                    .onSubmit { finder.next() }
                    .onKeyPress(.return, phases: .down) { press in
                        guard press.modifiers.contains(.shift) else { return .ignored }
                        finder.previous()
                        return .handled
                    }
                    .onExitCommand { finder.close() }
                    .help("Type to find text in the note")
                Text(finder.status)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize()
                    .accessibilityAddTraits(.updatesFrequently)
                ControlGroup {
                    Button("Previous Match", systemImage: "chevron.up") { finder.previous() }
                        .help("Previous match (⇧⌘G)")
                    Button("Next Match", systemImage: "chevron.down") { finder.next() }
                        .help("Next match (⌘G)")
                }
                .labelStyle(.iconOnly)
                .fixedSize()
                .disabled(finder.matches.isEmpty)
                Spacer(minLength: 0)
                Button("Done") { finder.close() }
                    .help("Close the find bar (Esc)")
            }
            .controlSize(.small)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            Divider()
        }
        .background(.bar)
        .onAppear { isFocused = true }
        // ⌘F again selects the text, so typing replaces it.
        .onChange(of: finder.fieldRequests) {
            isFocused = true
            selection = TextSelection(range: finder.query.startIndex..<finder.query.endIndex)
        }
    }
}
