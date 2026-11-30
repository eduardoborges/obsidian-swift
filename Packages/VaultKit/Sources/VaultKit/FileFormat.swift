import Foundation

/// The kinds of file Obsidian accepts, from help.obsidian.md's Accepted file formats. Obsidian adds only these
/// to a vault as attachments, and shows other files only when Show all file types is on.
public enum FileFormat: String, CaseIterable, Sendable {
    case markdown, base, canvas, image, video, audio, pdf

    /// Lowercase, without the dot.
    public var extensions: [String] {
        switch self {
        case .markdown: ["md"]
        case .base: ["base"]
        case .canvas: ["canvas"]
        case .image: ["avif", "bmp", "gif", "jpeg", "jpg", "png", "svg", "webp"]
        case .video: ["mkv", "mov", "mp4", "ogv", "webm"]
        // The help page lists webm under audio too. Video comes first, so a webm file counts as video. Obsidian's
        // own list also takes oga and opus.
        case .audio: ["flac", "m4a", "mp3", "oga", "ogg", "opus", "wav", "webm", "3gp"]
        case .pdf: ["pdf"]
        }
    }

    /// `ext` in any case, without the dot.
    public init?(pathExtension ext: String) {
        let ext = ext.lowercased()
        guard let format = Self.allCases.first(where: { $0.extensions.contains(ext) }) else { return nil }
        self = format
    }

    /// The format of a file path or name, like `Anexos/foto.PNG`.
    public init?(path: String) {
        self.init(pathExtension: (path as NSString).pathExtension)
    }

    public static let acceptedExtensions: Set<String> = Set(allCases.flatMap(\.extensions))

    public static func isAccepted(_ path: String) -> Bool {
        FileFormat(path: path) != nil
    }
}
