import Foundation

/// Links inside reading view. `Text` only follows URLs, so vault links travel as `vault-link:` URLs.
public enum NoteLink: Equatable, Sendable {
    case wiki(WikiLink)
    case path(String)

    private static let scheme = "vault-link"

    public init?(url: URL) {
        guard url.scheme == Self.scheme,
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return nil }
        let value = { (name: String) in items.first { $0.name == name }?.value }

        switch url.host() {
        case "wiki":
            self = .wiki(WikiLink(target: value("target") ?? "", heading: value("heading")))
        case "path":
            self = .path(value("path") ?? "")
        default:
            return nil
        }
    }

    public var url: URL? {
        var components = URLComponents()
        components.scheme = Self.scheme
        switch self {
        case .wiki(let link):
            components.host = "wiki"
            components.queryItems = [URLQueryItem(name: "target", value: link.target)]
            if let heading = link.heading {
                components.queryItems?.append(URLQueryItem(name: "heading", value: heading))
            }
        case .path(let path):
            components.host = "path"
            components.queryItems = [URLQueryItem(name: "path", value: path)]
        }
        return components.url
    }

    /// Web links open in the browser; anything without a scheme is a path inside the vault.
    public static func url(forMarkdownDestination destination: String) -> URL? {
        if let url = URL(string: destination), url.scheme != nil {
            return url
        }
        return NoteLink.path(destination).url
    }
}
