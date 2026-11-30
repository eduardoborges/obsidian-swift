import AppKit
import SwiftUI
import WebKit

/// Draws TeX formulas with MathJax and diagrams with Mermaid, from the copies in the app bundle (see
/// `Web/README.md`), in one web view that never shows on screen. Each picture is kept by its source and appearance,
/// so a formula that shows twice, or a note drawn again, renders once.
final class WebRenderer: NSObject {
    static let shared = WebRenderer()

    enum Appearance: Hashable {
        case light, dark

        init(_ appearance: NSAppearance) {
            self = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .dark : .light
        }

        init(_ scheme: ColorScheme) {
            self = scheme == .dark ? .dark : .light
        }
    }

    struct FormulaRequest: Hashable {
        let tex: String
        /// `$$…$$` and `$$` blocks, which MathJax draws larger, with limits above and below.
        let display: Bool
        /// The size of the text around the formula, in points.
        let fontSize: CGFloat
        let appearance: Appearance
    }

    // The images are done before anyone sees them, and nothing changes them after, so they can go between tasks.
    struct Formula: @unchecked Sendable {
        /// A vector image, sized in points.
        let image: NSImage
        /// How far it reaches below the baseline.
        let depth: CGFloat
    }

    struct DiagramRequest: Hashable {
        let source: String
        let appearance: Appearance
    }

    struct Diagram: @unchecked Sendable {
        let image: NSImage
        let links: [DiagramLink]
    }

    /// A node with the `internal-link` class, which opens the note its text names.
    struct DiagramLink: Hashable {
        let target: String
        /// In the image's points, from its top left corner.
        let frame: CGRect
    }

    /// What MathJax or Mermaid said about the source, or why the renderer couldn't run.
    struct Failure: Error, Hashable {
        let message: String
        /// A mistake in the source won't go away, so it's cached like a picture. A renderer that failed may work
        /// next time.
        var isInSource = true
    }

    typealias Rendered<Value> = Result<Value, Failure>

    private let formulas = RenderCache<FormulaRequest, Formula>()
    private let diagrams = RenderCache<DiagramRequest, Diagram>()
    private var page: Task<WKWebView?, Never>?
    private var pageLoaded: CheckedContinuation<Bool, Never>?
    private var pageURL: URL?

    func cachedFormula(_ request: FormulaRequest) -> Rendered<Formula>? {
        formulas.cached(request)
    }

    /// The page draws one picture at a time, so a formula waits for the ones asked for before it.
    func formula(_ request: FormulaRequest) async -> Rendered<Formula> {
        await formulas.value(for: request) { [self] in await renderFormula(request) }
    }

    func cachedDiagram(_ request: DiagramRequest) -> Rendered<Diagram>? {
        diagrams.cached(request)
    }

    func diagram(_ request: DiagramRequest) async -> Rendered<Diagram> {
        await diagrams.value(for: request) { [self] in await renderDiagram(request) }
    }

    /// Whether a render is under way, for the driver, which waits for pictures before a snapshot.
    var isRendering: Bool {
        formulas.isBusy || diagrams.isBusy
    }

    /// Everything rendered so far, for the driver.
    var formulaResults: [FormulaRequest: Rendered<Formula>] { formulas.results }
    var diagramResults: [DiagramRequest: Rendered<Diagram>] { diagrams.results }

    // MARK: Rendering

    private func renderFormula(_ request: FormulaRequest) async -> Rendered<Formula> {
        let result = await call(
            "return await renderMath(tex, display, fontSize, color)",
            ["tex": request.tex, "display": request.display, "fontSize": Double(request.fontSize), "color": Self.textColor(request.appearance)]
        )
        switch result {
        case .failure(let failure):
            return .failure(failure)
        case .success(let output):
            // With noerrors, MathJax draws a formula that doesn't parse as its source in a box, and says why.
            if let message = output["error"] as? String {
                return .failure(Failure(message: message))
            }
            guard let svg = output["svg"] as? String, let image = NSImage(data: Data(svg.utf8)),
                  let width = output["width"] as? Double, let height = output["height"] as? Double else {
                return .failure(Failure(message: "MathJax returned no picture", isInSource: false))
            }
            image.size = NSSize(width: width, height: height)
            image.accessibilityDescription = request.tex
            return .success(Formula(image: image, depth: output["depth"] as? Double ?? 0))
        }
    }

    private func renderDiagram(_ request: DiagramRequest) async -> Rendered<Diagram> {
        // Twice the points, for Retina screens. WebKit draws Mermaid's SVG, since AppKit's leaves out arrowheads.
        let result = await call(
            "return await renderMermaid(source, dark, scale)",
            ["source": request.source, "dark": request.appearance == .dark, "scale": 2]
        )
        switch result {
        case .failure(let failure):
            return .failure(failure)
        case .success(let output):
            if let message = output["error"] as? String {
                return .failure(Failure(message: message))
            }
            guard let png = (output["png"] as? String)?.split(separator: ",", maxSplits: 1).last,
                  let data = Data(base64Encoded: String(png)), let image = NSImage(data: data),
                  let width = output["width"] as? Double, let height = output["height"] as? Double else {
                return .failure(Failure(message: "Mermaid returned no picture", isInSource: false))
            }
            image.size = NSSize(width: width, height: height)
            image.accessibilityDescription = "Diagram"
            let links = (output["links"] as? [[String: Any]] ?? []).compactMap { link -> DiagramLink? in
                guard let target = link["target"] as? String, let x = link["x"] as? Double, let y = link["y"] as? Double,
                      let width = link["width"] as? Double, let height = link["height"] as? Double else { return nil }
                return DiagramLink(target: target, frame: CGRect(x: x, y: y, width: width, height: height))
            }
            return .success(Diagram(image: image, links: links))
        }
    }

    /// Runs a function of `renderer.js`, which returns an object.
    private func call(_ script: String, _ arguments: [String: Any]) async -> Rendered<[String: Any]> {
        guard let webView = await loadedPage() else {
            return .failure(Failure(message: "The renderer didn't load", isInSource: false))
        }
        do {
            let output = try await webView.callAsyncJavaScript(script, arguments: arguments, contentWorld: .page)
            guard let output = output as? [String: Any] else {
                return .failure(Failure(message: "The renderer returned nothing", isInSource: false))
            }
            return .success(output)
        } catch {
            return .failure(Failure(message: error.localizedDescription, isInSource: false))
        }
    }

    /// The text's color in `appearance`, solid, since a color with alpha would let lines show through where glyphs
    /// overlap.
    private static func textColor(_ appearance: Appearance) -> String {
        var hex = appearance == .dark ? "#dddddd" : "#262626"
        NSAppearance(named: appearance == .dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
            guard let text = NSColor.labelColor.usingColorSpace(.sRGB),
                  let background = NSColor.textBackgroundColor.usingColorSpace(.sRGB) else { return }
            let alpha = text.alphaComponent
            let components = [
                (text.redComponent, background.redComponent),
                (text.greenComponent, background.greenComponent),
                (text.blueComponent, background.blueComponent),
            ].map { front, back in Int(((front * alpha + back * (1 - alpha)) * 255).rounded()) }
            hex = "#" + components.map { String(format: "%02x", $0) }.joined()
        }
        return hex
    }

    // MARK: Page

    private func loadedPage() async -> WKWebView? {
        if page == nil {
            page = Task { await loadPage() }
        }
        let webView = await page?.value
        if webView == nil {
            // Tries again on the next render.
            page = nil
        }
        return webView
    }

    private func loadPage() async -> WKWebView? {
        guard let url = Bundle.main.url(forResource: "renderer", withExtension: "html", subdirectory: "Web") else { return nil }
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 1200, height: 900), configuration: configuration)
        webView.navigationDelegate = self
        pageURL = url
        let loaded = await withCheckedContinuation { continuation in
            pageLoaded = continuation
            webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        }
        return loaded ? webView : nil
    }

    private func finishLoading(_ loaded: Bool) {
        pageLoaded?.resume(returning: loaded)
        pageLoaded = nil
    }
}

extension WebRenderer: WKNavigationDelegate {
    /// The page stays the renderer: links and scripts can't take it anywhere else.
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        navigationAction.request.url?.standardizedFileURL == pageURL?.standardizedFileURL ? .allow : .cancel
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        finishLoading(true)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        finishLoading(false)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        finishLoading(false)
    }

    /// The page's process can quit, as under memory pressure. The next render loads it again.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        finishLoading(false)
        page = nil
    }
}

/// Results by request, with at most one render under way for each.
private final class RenderCache<Request: Hashable, Value: Sendable> {
    private(set) var results: [Request: WebRenderer.Rendered<Value>] = [:]
    private var pending: [Request: Task<WebRenderer.Rendered<Value>, Never>] = [:]
    /// Enough for every formula of a long note in both appearances. Past it, the cache starts over.
    private let limit = 2000

    var isBusy: Bool { !pending.isEmpty }

    func cached(_ request: Request) -> WebRenderer.Rendered<Value>? {
        results[request]
    }

    func value(for request: Request, render: @escaping () async -> WebRenderer.Rendered<Value>) async -> WebRenderer.Rendered<Value> {
        if let result = results[request] { return result }
        if let task = pending[request] { return await task.value }
        let task = Task { await render() }
        pending[request] = task
        let result = await task.value
        pending[request] = nil
        if case .failure(let failure) = result, !failure.isInSource { return result }
        if results.count >= limit {
            results.removeAll()
        }
        results[request] = result
        return result
    }
}
