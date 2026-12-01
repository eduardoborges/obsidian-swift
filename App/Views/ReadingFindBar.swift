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
                    // Obsidian tints the field red when nothing matches.
                    .overlay {
                        if !finder.query.isEmpty, finder.matches.isEmpty {
                            RoundedRectangle(cornerRadius: 5)
                                .fill(Color.red.opacity(0.2))
                                .allowsHitTesting(false)
                        }
                    }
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
                    .accessibilityLabel(finder.spokenStatus)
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
        // The field's text is selected when the bar opens and on each ⌘F, so typing replaces it.
        .onAppear(perform: focusField)
        .onChange(of: finder.fieldRequests, focusField)
    }

    private func focusField() {
        isFocused = true
        selection = TextSelection(range: finder.query.startIndex..<finder.query.endIndex)
    }
}

/// Hands the finder the scroll view it sits in, where it reads the selected text from.
struct FinderScrollViewAnchor: NSViewRepresentable {
    let finder: ReadingFinder

    func makeNSView(context: Context) -> AnchorView {
        AnchorView(finder: finder)
    }

    func updateNSView(_ view: AnchorView, context: Context) {
        view.finder = finder
        finder.scrollView = view.enclosingScrollView
    }

    final class AnchorView: NSView {
        weak var finder: ReadingFinder?

        init(finder: ReadingFinder) {
            self.finder = finder
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            finder?.scrollView = enclosingScrollView
        }

        // Clicks go to the text over it.
        override func hitTest(_ point: NSPoint) -> NSView? {
            nil
        }
    }
}
