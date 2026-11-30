import SwiftUI
import VaultKit
import WebKit

/// A web page card. It shows the page's title, icon and address, and a click loads the page itself in the card.
struct CanvasLinkContent: View {
    let id: String
    let address: String
    let isLive: Bool
    let viewer: CanvasViewer
    @State private var metadata: WebPageMetadata?
    @State private var icon: LoadedImage?

    /// Only web pages load in the card. Other addresses, like `mailto:`, open in their app.
    private var webURL: URL? {
        guard let url = URL(string: address), ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return nil }
        return url
    }

    var body: some View {
        if isLive, let url = webURL {
            CanvasWebView(url: url)
        } else {
            Button {
                if webURL != nil {
                    viewer.setLive(id, true)
                } else {
                    viewer.openInBrowser(address)
                }
            } label: {
                preview
            }
            .buttonStyle(.plain)
            .help(webURL == nil ? "Open \(address)" : "Load the page in the card")
            .task(id: address) {
                guard let url = webURL else { return }
                let loaded = await WebPageMetadataLoader.shared.metadata(for: url)
                guard !Task.isCancelled else { return }
                metadata = loaded
                if let iconURL = loaded.iconURL {
                    icon = await EmbedImageLoader.shared.image(from: iconURL)
                }
            }
        }
    }

    private var preview: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                Group {
                    if let icon {
                        EmbedPicture(image: icon)
                            .aspectRatio(icon.naturalSize, contentMode: .fit)
                    } else {
                        Image(systemName: "globe")
                            .font(.system(size: 18))
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(width: 22, height: 22)
                .accessibilityHidden(true)
                Text(metadata?.title ?? host)
                    .font(.system(size: 17, weight: .semibold))
                    .lineLimit(3)
            }
            Text(address)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .truncationMode(.middle)
            Spacer(minLength: 0)
            Label(webURL == nil ? "Click to open" : "Click to load the page", systemImage: webURL == nil ? "arrow.up.forward.app" : "globe")
                .font(.system(size: 13))
                .foregroundStyle(.tint)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .contentShape(.rect)
    }

    private var host: String {
        webURL?.host() ?? address
    }
}

/// The live page in a link card. Links that open a new window open in the browser instead.
struct CanvasWebView: NSViewRepresentable {
    let url: URL

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> WKWebView {
        let view = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())
        view.uiDelegate = context.coordinator
        view.setAccessibilityLabel("Web page, \(url.host() ?? url.absoluteString)")
        load(url, in: view, context: context)
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {
        if context.coordinator.requested != url {
            load(url, in: view, context: context)
        }
    }

    private func load(_ url: URL, in view: WKWebView, context: Context) {
        context.coordinator.requested = url
        view.load(URLRequest(url: url))
    }

    final class Coordinator: NSObject, WKUIDelegate {
        var requested: URL?

        func webView(
            _ webView: WKWebView,
            createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction,
            windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            if let url = navigationAction.request.url {
                NSWorkspace.shared.open(url)
            }
            return nil
        }
    }
}

/// Fetches the start of web pages for their title and icon, once per address while the app runs.
final class WebPageMetadataLoader {
    static let shared = WebPageMetadataLoader()

    private var cache: [URL: WebPageMetadata] = [:]
    private var loading: [URL: Task<WebPageMetadata, Never>] = [:]
    /// The title and icon links sit near the top, and some pages run to megabytes.
    nonisolated private static let maximumBytes = 512 * 1024

    func metadata(for url: URL) async -> WebPageMetadata {
        if let cached = cache[url] {
            return cached
        }
        let task = loading[url] ?? Task.detached { await Self.fetch(url) }
        loading[url] = task
        let metadata = await task.value
        loading[url] = nil
        cache[url] = metadata
        return metadata
    }

    nonisolated private static func fetch(_ url: URL) async -> WebPageMetadata {
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue("text/html,application/xhtml+xml", forHTTPHeaderField: "Accept")
        guard let (bytes, response) = try? await URLSession.shared.bytes(for: request) else {
            return WebPageMetadata(html: "", url: url)
        }
        var data = Data()
        do {
            for try await byte in bytes {
                data.append(byte)
                if data.count >= maximumBytes { break }
            }
        } catch {
            // What arrived before the connection dropped may hold the title already.
        }
        let encoding = response.textEncodingName.map {
            String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringConvertIANACharSetNameToEncoding($0 as CFString)))
        }
        let html = encoding.flatMap { String(data: data, encoding: $0) } ?? String(decoding: data, as: UTF8.self)
        return WebPageMetadata(html: html, url: response.url ?? url)
    }
}
