import AppKit
import SwiftUI
import VaultKit

/// Shows what a canvas holds until the app can draw the board: its cards, groups and connections, and
/// anything in the file that breaks the format.
struct CanvasPlaceholderView: View {
    let item: VaultItem
    @State private var document: CanvasDocument?

    var body: some View {
        Group {
            if let loadError = document?.loadError {
                ContentUnavailableView("Can't Open This Canvas", systemImage: "rectangle.3.group", description: Text(loadError))
            } else if let canvas = document?.canvas {
                ContentUnavailableView {
                    Label(item.name, systemImage: "rectangle.3.group")
                } description: {
                    Text(summary(of: canvas))
                    Text("This app can't draw canvases yet.")
                } actions: {
                    if !canvas.problems.isEmpty {
                        ProblemList(problems: canvas.problems)
                    }
                }
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .textBackgroundColor))
        .task(id: item.url) {
            document = CanvasDocument(item: item)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            // Obsidian or sync may have changed the file while the app was in the background.
            document?.load()
        }
    }

    private func summary(of canvas: CanvasFile) -> LocalizedStringKey {
        let groups = canvas.nodes.count(where: \.isGroup)
        let cards = canvas.nodes.count - groups
        let connections = canvas.edges.count
        if cards + groups + connections == 0 {
            return "This canvas is empty."
        }
        return "^[\(cards) card](inflect: true), ^[\(groups) group](inflect: true) and ^[\(connections) connection](inflect: true)."
    }
}

/// The first few problems in the file, so a broken canvas says what's wrong with it.
private struct ProblemList: View {
    let problems: [CanvasProblem]
    private let shown = 5

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(problems.prefix(shown).enumerated()), id: \.offset) { _, problem in
                Label(problem.description, systemImage: problem.preventsSaving ? "exclamationmark.octagon.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(problem.preventsSaving ? .red : .orange)
            }
            if problems.count > shown {
                Text("^[\(problems.count - shown) more problem](inflect: true)")
                    .foregroundStyle(.secondary)
            }
        }
        .font(.callout)
        .frame(maxWidth: 460, alignment: .leading)
    }
}
