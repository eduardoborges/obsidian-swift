import Foundation

/// Links inside reading view. `Text` only follows URLs, so vault links travel as `vault-link:` URLs.
public enum NoteLink: Equatable, Sendable {
    case wiki(WikiLink)
    case path(String)
    /// An `obsidian://` or `obsidian-swift://` link, which the app runs itself rather than handing it to the
    /// system, so a click in a note never reaches Obsidian.app.
    case uri(URL)
    /// A `#tag` in a note, without the `#`. A click searches the vault for it, as in Obsidian.
    case tag(String)

    private static let scheme = "vault-link"

    public init?(url: URL) {
        if let scheme = url.scheme?.lowercased(), ObsidianURI.schemes.contains(scheme) {
            self = .uri(url)
            return
        }
        guard url.scheme == Self.scheme,
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return nil }
        let value = { (name: String) in items.first { $0.name == name }?.value }

        switch url.host() {
        case "wiki":
            self = .wiki(WikiLink(target: value("target") ?? "", heading: value("heading")))
        case "path":
            self = .path(value("path") ?? "")
        case "tag":
            self = .tag(value("name") ?? "")
        default:
            return nil
        }
    }

    public var url: URL? {
        if case .uri(let url) = self { return url }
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
        case .tag(let name):
            components.host = "tag"
            components.queryItems = [URLQueryItem(name: "name", value: name)]
        case .uri:
            return nil
        }
        return components.url
    }

    /// Web links open in the browser; anything without a scheme is a path inside the vault.
    public static func url(forMarkdownDestination destination: String) -> URL? {
        if let url = obsidianURL(destination) ?? URL(string: destination), url.scheme != nil {
            return url
        }
        return NoteLink.path(destination).url
    }

    /// An `obsidian://` or `obsidian-swift://` link typed in a note. Once `URL(string:)` has a raw character to
    /// encode, as the `á` in `file=Diário%2FNota`, it encodes the `%` of the escapes too, and `%2F` would reach
    /// the link as text. So only what a URL can't hold is encoded here. Web links stay with `URL(string:)`, which
    /// turns a host like `pão.example` into punycode.
    private static func obsidianURL(_ destination: String) -> URL? {
        let scheme = destination.prefix { $0 != ":" }.lowercased()
        guard ObsidianURI.schemes.contains(scheme) else { return nil }
        return URL(string: destination, encodingInvalidCharacters: false)
            ?? destination.addingPercentEncoding(withAllowedCharacters: obsidianURLCharacters)
                .flatMap { URL(string: $0, encodingInvalidCharacters: false) }
    }

    /// What an `obsidian://` link can hold as it is, `%` included.
    private static let obsidianURLCharacters = CharacterSet.urlQueryAllowed
        .union(.urlPathAllowed)
        .union(.urlFragmentAllowed)
        .union(CharacterSet(charactersIn: "%#"))
}
