import Foundation

/// What an embedded file shows as, by its extension.
public enum EmbedKind: Hashable, Sendable {
    case image, pdf, video, audio, note, base, canvas, other

    /// The formats Obsidian accepts. Its list has `webm` under both audio and video, and here it counts as video.
    public init(fileExtension: String) {
        switch fileExtension.lowercased() {
        case "avif", "bmp", "gif", "jpeg", "jpg", "png", "svg", "webp": self = .image
        case "pdf": self = .pdf
        case "mkv", "mov", "mp4", "ogv", "webm": self = .video
        case "flac", "m4a", "mp3", "ogg", "wav", "3gp": self = .audio
        case "md": self = .note
        case "base": self = .base
        case "canvas": self = .canvas
        default: self = .other
        }
    }

    public init(file: VaultItem) {
        switch file.kind {
        case .note: self = .note
        case .base: self = .base
        case .canvas: self = .canvas
        case .folder: self = .other
        case .attachment: self.init(fileExtension: file.url.pathExtension)
        }
    }

    /// For a link that hasn't been resolved yet: a target without an extension names a note.
    init(linkTarget: String) {
        let name = linkTarget.split(separator: "/").last.map(String.init) ?? linkTarget
        let fileExtension = (name as NSString).pathExtension
        self = fileExtension.isEmpty ? .note : EmbedKind(fileExtension: fileExtension)
    }
}

/// A file shown in place of its link: `![[file]]`, or a Markdown image `![alt](path)`.
public struct Embed: Hashable, Sendable {
    public enum Source: Hashable, Sendable {
        case wiki(WikiLink)
        /// A path relative to the note or the vault root, or a web address. `alt` is without its size.
        case markdown(destination: String, alt: String)
    }

    public let source: Source
    /// `|300` or `|640x480`, after the alias of a wikilink or at the end of a Markdown image's alt text.
    public let size: EmbedSize?

    public init(_ link: WikiLink) {
        source = .wiki(link)
        size = link.size
    }

    /// `![Engelbart|100x145](…)` and `![300](…)` set a size, as wikilink aliases do.
    public init(markdownDestination destination: String, alt: String) {
        var alt = alt
        var size: EmbedSize?
        if let parsed = EmbedSize(alt.trimmingCharacters(in: .whitespaces)) {
            size = parsed
            alt = ""
        } else if let pipe = alt.lastIndex(of: "|"), let parsed = EmbedSize(alt[alt.index(after: pipe)...].trimmingCharacters(in: .whitespaces)) {
            size = parsed
            alt = String(alt[..<pipe]).trimmingCharacters(in: .whitespaces)
        }
        source = .markdown(destination: destination, alt: alt)
        self.size = size
    }

    /// A web address, or a `data:` URI that holds the image itself, for a Markdown image that isn't in the vault.
    public var remoteURL: URL? {
        guard case .markdown(let destination, _) = source,
              let url = URL(string: destination),
              let scheme = url.scheme?.lowercased(), ["http", "https", "data"].contains(scheme) else { return nil }
        return url
    }

    /// What the link names, before it's resolved. Web images count as images whatever their address ends in.
    public var kind: EmbedKind {
        switch source {
        case .wiki(let link):
            return EmbedKind(linkTarget: link.target)
        case .markdown:
            if remoteURL != nil { return .image }
            return EmbedKind(linkTarget: markdownPath ?? "")
        }
    }

    /// The heading, `^block` or PDF fragment after `#`.
    public var subpath: String? {
        switch source {
        case .wiki(let link):
            return link.heading
        case .markdown(let destination, _):
            guard remoteURL == nil, let hash = destination.firstIndex(of: "#") else { return nil }
            let fragment = destination[destination.index(after: hash)...]
            return fragment.removingPercentEncoding ?? String(fragment)
        }
    }

    /// The embed as the note writes it, without a size, for one whose file is missing: `![[name]]`.
    public var linkText: String {
        switch source {
        case .wiki(let link):
            return "![[\(link.target)\(link.heading.map { "#" + $0 } ?? "")]]"
        case .markdown(let destination, let alt):
            return "![\(alt)](\(destination))"
        }
    }

    /// The name of what the embed shows, for a label or a link to it.
    public var displayText: String {
        switch source {
        case .wiki(let link):
            return link.displayText
        case .markdown(let destination, let alt):
            if !alt.isEmpty { return alt }
            // A `data:` URI's text is the whole image, often hundreds of kilobytes of base64.
            if destination.prefix(5).lowercased() == "data:" { return "" }
            return markdownPath ?? destination
        }
    }

    /// A Markdown destination without its `#fragment`, percent-decoded.
    private var markdownPath: String? {
        guard case .markdown(let destination, _) = source else { return nil }
        let (path, _) = destination[...].splitOnce("#")
        return path.removingPercentEncoding ?? String(path)
    }
}

extension LinkResolver {
    /// The vault file an embed shows. A Markdown path is tried relative to the note and to the vault root,
    /// then by file name the way a wikilink is, since the "Shortest path when possible" link format can leave
    /// just the name. `./` and `../` start from the note's folder.
    public func resolve(_ embed: Embed, from notePath: String) -> VaultItem? {
        switch embed.source {
        case .wiki(let link):
            return resolve(link)
        case .markdown(let destination, _):
            guard embed.remoteURL == nil else { return nil }
            if let file = resolve(markdownPath: destination, from: notePath) {
                return file
            }
            let (path, _) = destination[...].splitOnce("#")
            guard let decoded = path.removingPercentEncoding else { return nil }
            return resolve(WikiLink(target: Self.vaultPath(of: decoded, from: notePath) ?? decoded))
        }
    }

    /// `../Anexos/x.png` from `Projetos/Nota.md` is `Anexos/x.png`. `nil` when the path has no `.` or `..`
    /// folders, or climbs above the vault folder.
    private static func vaultPath(of path: String, from notePath: String) -> String? {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.contains(where: { $0 == "." || $0 == ".." }) else { return nil }

        var folders = notePath.split(separator: "/").dropLast()
        for part in parts {
            switch part {
            case ".", "":
                continue
            case "..":
                guard folders.popLast() != nil else { return nil }
            default:
                folders.append(part)
            }
        }
        return folders.joined(separator: "/")
    }
}
