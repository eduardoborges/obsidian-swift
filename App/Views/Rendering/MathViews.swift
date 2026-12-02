import AppKit
import SwiftUI
import VaultKit

extension EnvironmentValues {
    /// The size of the text inline formulas sit in, so a formula in a heading is as large as the heading. Nil for
    /// the body text's.
    @Entry var mathFontSize: CGFloat?
}

/// A `$$` block, or a `$$…$$` formula with its own line, centered in reading view. A wide one shrinks to fit the
/// column. One that doesn't render shows its TeX, with MathJax's message in its help.
struct MathBlockView: View {
    let tex: String
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.rendersStill) private var rendersStill
    @Environment(\.typography) private var typography
    @State private var rendered: (request: WebRenderer.FormulaRequest, result: WebRenderer.Rendered<WebRenderer.Formula>)?

    var body: some View {
        let request = WebRenderer.FormulaRequest(tex: tex, display: true, fontSize: typography.bodySize, appearance: .init(colorScheme))
        let result = rendered?.request == request ? rendered?.result : WebRenderer.shared.cachedFormula(request)
        Group {
            switch result {
            case .success(let formula)?:
                Image(nsImage: formula.image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: formula.image.size.width)
                    .accessibilityLabel("Formula")
                    .accessibilityValue(tex)
                    // An empty one draws nothing, as in Obsidian, and has nothing to read out.
                    .accessibilityHidden(tex.allSatisfy(\.isWhitespace))
            case .failure(let failure)?:
                FormulaSource(tex: tex, failure: failure)
            case nil where rendersStill:
                // A picture can't wait for the formula.
                Text(tex).font(.system(size: typography.codeSize, design: .monospaced))
            case nil:
                // About a line's height, so the text below doesn't jump far when it renders.
                Color.clear.frame(height: typography.bodySize * 2)
            }
        }
        .frame(maxWidth: .infinity)
        .task(id: request) {
            let result = await WebRenderer.shared.formula(request)
            guard !Task.isCancelled else { return }
            rendered = (request, result)
        }
    }
}

/// The TeX of a formula that doesn't render, in red, with the reason in its help.
struct FormulaSource: View {
    let tex: String
    let failure: WebRenderer.Failure
    @Environment(\.typography) private var typography

    var body: some View {
        Text(tex)
            .font(.system(size: typography.codeSize, design: .monospaced))
            .foregroundStyle(.red)
            .help(failure.message)
            .accessibilityLabel("Formula that doesn't render")
            .accessibilityValue(tex)
    }
}
