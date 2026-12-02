import SwiftUI
import VaultKit

extension EnvironmentValues {
    /// How wide an image in a line of text can get. `nil` lets it fill the text's column. A table sets a width,
    /// since its columns grow to fit what's in them.
    @Entry var inlineImageWidthLimit: CGFloat?
}

extension BlockContext {
    /// Where the image that an embed in a line of text shows comes from: a vault image or the web.
    func imageLocation(for run: InlineRun) -> ImageLocation? {
        guard case .embed(let embed) = run.kind, embed.kind == .image else { return nil }
        if let url = embed.remoteURL {
            return .web(url)
        }
        guard let file = file(for: embed), EmbedKind(file: file) == .image else { return nil }
        return .file(file.url)
    }
}

extension InlineRun {
    var isMath: Bool {
        if case .math = kind { true } else { false }
    }
}

/// Text with images or formulas in its lines. An image inside `Text` can't be resized, so each one goes in already
/// scaled: to the size its link asks for, or its own width, no wider than the text's column. A formula goes in at
/// the size of the text, on its baseline.
struct InlineImageText: View {
    let runs: [InlineRun]
    let context: BlockContext
    @Environment(\.inlineImageWidthLimit) private var widthLimit
    @Environment(\.mathFontSize) private var mathFontSize
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.rendersStill) private var rendersStill
    @Environment(\.typography) private var typography
    @Environment(\.marksInlineLinks) private var marksLinks
    @State private var images: [ImageLocation: Phase] = [:]
    @State private var formulas: [WebRenderer.FormulaRequest: WebRenderer.Rendered<WebRenderer.Formula>] = [:]
    @State private var columnWidth: CGFloat?

    private enum Phase {
        case loaded(LoadedImage)
        /// Shows as a link to the file.
        case failed
    }

    /// The index's generation goes up when a file in the vault changes, so an edited image loads again.
    private struct Reload: Hashable {
        let locations: [ImageLocation]
        let generation: Int
    }

    var body: some View {
        let locations = runs.compactMap(context.imageLocation(for:))
        composed
            .lineSpacing(typography.lineSpacing)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: widthLimit == nil ? .infinity : nil, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { columnWidth = $0 }
            .task(id: Reload(locations: locations, generation: context.vault?.indexGeneration ?? 0)) {
                for location in locations {
                    let image = await EmbedImageLoader.shared.image(at: location)
                    guard !Task.isCancelled else { return }
                    images[location] = image.map(Phase.loaded) ?? .failed
                }
            }
            .task(id: formulaRequests) {
                for request in formulaRequests where formulas[request] == nil {
                    let result = await WebRenderer.shared.formula(request)
                    guard !Task.isCancelled else { return }
                    formulas[request] = result
                }
            }
    }

    private var formulaRequests: [WebRenderer.FormulaRequest] {
        runs.compactMap { run in
            guard case .math(let isDisplay) = run.kind else { return nil }
            return formulaRequest(run.text, display: isDisplay)
        }
    }

    /// The size of the text the formulas sit in.
    private var fontSize: CGFloat {
        mathFontSize ?? typography.bodySize
    }

    private func formulaRequest(_ tex: String, display: Bool) -> WebRenderer.FormulaRequest {
        WebRenderer.FormulaRequest(tex: tex, display: display, fontSize: fontSize, appearance: .init(colorScheme))
    }

    private var composed: Text {
        var pieces: [Text] = []
        var pending: [InlineRun] = []
        func flushText() {
            guard !pending.isEmpty else { return }
            pieces.append(InlineText.text(pending, context: context, typography: typography, marksLinks: marksLinks))
            pending = []
        }

        for run in runs {
            if case .math(let isDisplay) = run.kind {
                let request = formulaRequest(run.text, display: isDisplay)
                switch formulas[request] ?? WebRenderer.shared.cachedFormula(request) {
                case .success(let formula)?:
                    flushText()
                    pieces.append(Text(Image(nsImage: formula.image)).baselineOffset(-formula.depth))
                case .failure?:
                    flushText()
                    let source = Text(run.text).font(.system(size: fontSize * 0.9, design: .monospaced)).foregroundStyle(.red)
                    pieces.append(source)
                case nil:
                    // A picture can't wait for one, so it shows the TeX.
                    if rendersStill { pending.append(run) }
                }
                continue
            }
            guard case .embed(let embed) = run.kind, let location = context.imageLocation(for: run) else {
                pending.append(run)
                continue
            }
            switch images[location] {
            case .loaded(let image):
                flushText()
                pieces.append(Text(Image(nsImage: scaled(image, for: embed))))
            case .failed:
                pending.append(run)
            case nil:
                // Still loading.
                continue
            }
        }
        flushText()
        return Text(joining: pieces)
    }

    private func scaled(_ image: LoadedImage, for embed: Embed) -> NSImage {
        // A table's limit is used as is, since measuring a cell would give the width of its text.
        let maxWidth = min(widthLimit ?? columnWidth ?? Typography.readableWidth, Typography.readableWidth)
        guard let copy = image.image.copy() as? NSImage else { return image.image }
        copy.size = EmbedSize.displaySize(natural: image.naturalSize, requested: embed.size, maxWidth: maxWidth)
        copy.accessibilityDescription = embed.displayText
        return copy
    }
}
