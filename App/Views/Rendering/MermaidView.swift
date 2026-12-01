import SwiftUI
import VaultKit

/// A ```mermaid block drawn as its diagram, in reading view and the editor. As in Obsidian, a node with the
/// `internal-link` class (`class A,B internal-link;`) opens the note its text names. A wide diagram shrinks to fit
/// the column. One that doesn't parse shows its code under Mermaid's message.
struct MermaidView: View {
    let source: String
    let context: BlockContext
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.typography) private var typography
    @State private var rendered: (request: WebRenderer.DiagramRequest, result: WebRenderer.Rendered<WebRenderer.Diagram>)?

    var body: some View {
        let request = WebRenderer.DiagramRequest(source: source, appearance: .init(colorScheme))
        let result = rendered?.request == request ? rendered?.result : WebRenderer.shared.cachedDiagram(request)
        Group {
            switch result {
            case .success(let diagram)?:
                DiagramImage(diagram: diagram, context: context)
            case .failure(let failure)?:
                failureView(failure)
            case nil:
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, minHeight: 80)
                    .accessibilityLabel("Drawing diagram")
            }
        }
        .task(id: request) {
            let result = await WebRenderer.shared.diagram(request)
            guard !Task.isCancelled else { return }
            rendered = (request, result)
        }
    }

    private func failureView(_ failure: WebRenderer.Failure) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("The diagram has an error", systemImage: "exclamationmark.triangle")
                .font(.callout.weight(.semibold))
                .foregroundStyle(.red)
            // Monospaced, so the `^` under a parse error points at the right column of the line above it.
            Text(failure.message)
                .font(.callout.monospaced())
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
            Text(source)
                .font(.system(size: typography.codeSize, design: .monospaced))
                .textSelection(.enabled)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 10))
    }
}

/// The picture, with a button over each node that links to a note.
private struct DiagramImage: View {
    let diagram: WebRenderer.Diagram
    let context: BlockContext

    var body: some View {
        let size = diagram.image.size
        Image(nsImage: diagram.image)
            .resizable()
            .aspectRatio(contentMode: .fit)
            .frame(maxWidth: size.width)
            .accessibilityLabel("Diagram")
            .overlay {
                GeometryReader { proxy in
                    let scale = size.width > 0 ? proxy.size.width / size.width : 1
                    ForEach(diagram.links, id: \.self) { link in
                        let action = context.diagramLinkExists(link.target) ? "Open" : "Create"
                        Button {
                            context.followDiagramLink(link.target)
                        } label: {
                            Color.clear.contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .frame(width: link.frame.width * scale, height: link.frame.height * scale)
                        .position(x: link.frame.midX * scale, y: link.frame.midY * scale)
                        .pointerStyle(.link)
                        .help("\(action) “\(link.target)”")
                        .accessibilityLabel("\(action) \(link.target)")
                    }
                }
            }
            .frame(maxWidth: .infinity)
    }
}

extension BlockContext {
    /// Opens the note a diagram's node names, the way a wikilink with that text would, from the note the diagram is in.
    func followDiagramLink(_ target: String) {
        vault?.follow(.wiki(WikiLink(linkText: target)), from: notePath.isEmpty ? nil : notePath)
    }

    /// Whether that note exists. Following a node whose note doesn't creates it, as an unresolved wikilink does.
    func diagramLinkExists(_ target: String) -> Bool {
        let link = WikiLink(linkText: target)
        return (notePath.isEmpty ? resolver.resolve(link) : resolver.resolve(link, from: notePath)) != nil
    }
}
