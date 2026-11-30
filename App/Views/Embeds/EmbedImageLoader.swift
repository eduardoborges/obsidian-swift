import AppKit
import ImageIO
import UniformTypeIdentifiers

/// An image ready to draw, with the size it has on its own.
struct LoadedImage {
    let image: NSImage
    /// In points, as `NSImage` counts them: the file's pixels at its resolution.
    let naturalSize: CGSize
    /// A GIF with more than one frame, which only an `NSImageView` plays.
    let isAnimated: Bool
}

/// Where an embedded image comes from.
enum ImageLocation: Hashable {
    /// A file in the vault.
    case file(URL)
    /// A Markdown image's web address.
    case web(URL)
}

/// Loads the images that embeds show. They decode off the main thread, at no more pixels than the readable
/// width can show. A file stays in memory until its modification date changes, and a web image until the app
/// quits or needs the memory. Reading view and the editor share one loader, so an image shown in both decodes once.
final class EmbedImageLoader {
    static let shared = EmbedImageLoader()

    private final class Entry {
        let modified: Date?
        let image: LoadedImage
        init(modified: Date?, image: LoadedImage) {
            self.modified = modified
            self.image = image
        }
    }

    /// A decode in flight. A file's date is part of it, so a load that starts after the file changed doesn't
    /// wait for the old bytes and cache them under the new date.
    private struct Load: Hashable {
        let url: URL
        let modified: Date?
    }

    private let cache = NSCache<NSURL, Entry>()
    private var loading: [Load: Task<DecodedImage?, Never>] = [:]

    private init() {
        // A few dozen screenshots at the readable width.
        cache.totalCostLimit = 256 << 20
    }

    func image(at location: ImageLocation) async -> LoadedImage? {
        switch location {
        case .file(let url): await image(at: url)
        case .web(let url): await image(from: url)
        }
    }

    /// `nil` when the file is gone or isn't an image.
    func image(at url: URL) async -> LoadedImage? {
        // Not `URL.resourceValues`, which can hand back a date it read earlier.
        let modified = (try? FileManager.default.attributesOfItem(atPath: url.path(percentEncoded: false)))?[.modificationDate] as? Date
        if let entry = cache.object(forKey: url as NSURL), entry.modified == modified {
            return entry.image
        }

        // Several views can ask for the same file at once, as when a note shows it twice.
        let load = Load(url: url, modified: modified)
        let task = loading[load] ?? Task.detached(priority: .userInitiated) {
            (try? Data(contentsOf: url, options: .mappedIfSafe)).flatMap(DecodedImage.init)
        }
        loading[load] = task
        let decoded = await task.value
        loading[load] = nil
        if let entry = cache.object(forKey: url as NSURL), entry.modified == modified {
            return entry.image
        }
        guard let decoded, let image = LoadedImage(decoded) else { return nil }
        cache.setObject(Entry(modified: modified, image: image), forKey: url as NSURL, cost: decoded.cost)
        return image
    }

    /// `nil` when the address can't be reached or doesn't send an image.
    func image(from url: URL) async -> LoadedImage? {
        // App Transport Security blocks plain http, so the request would only fail.
        guard !url.isInsecureWebAddress else { return nil }
        if let entry = cache.object(forKey: url as NSURL) {
            return entry.image
        }
        let load = Load(url: url, modified: nil)
        let task = loading[load] ?? Task.detached(priority: .userInitiated) {
            guard let (data, response) = try? await URLSession.shared.data(from: url),
                  (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? true else { return nil }
            return DecodedImage(data)
        }
        loading[load] = task
        let decoded = await task.value
        loading[load] = nil
        if let entry = cache.object(forKey: url as NSURL) {
            return entry.image
        }
        guard let decoded, let image = LoadedImage(decoded) else { return nil }
        cache.setObject(Entry(modified: nil, image: image), forKey: url as NSURL, cost: decoded.cost)
        return image
    }
}

/// What a background thread hands back: `NSImage` isn't `Sendable`, so it's made on the main thread.
nonisolated private enum DecodedImage: Sendable {
    case bitmap(CGImage, naturalSize: CGSize)
    /// SVGs, which ImageIO can't read, and GIFs with several frames, which play from their own data.
    case data(Data, isAnimated: Bool)

    /// Twice the readable width covers a Retina screen. Larger images decode smaller, which saves most of
    /// their memory: a 2880 by 1800 screenshot takes about 20 MB in full.
    private static let maxPixelWidth = 2 * Typography.readableWidth

    init?(_ data: Data) {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetType(source) != nil, CGImageSourceGetCount(source) > 0 else {
            self = .data(data, isAnimated: false)
            return
        }
        if CGImageSourceGetCount(source) > 1, CGImageSourceGetType(source) as String? == UTType.gif.identifier {
            self = .data(data, isAnimated: true)
            return
        }

        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
        guard var width = properties[kCGImagePropertyPixelWidth] as? CGFloat,
              var height = properties[kCGImagePropertyPixelHeight] as? CGFloat, width > 0, height > 0 else { return nil }
        // EXIF orientations 5 to 8 turn the picture on its side.
        if let orientation = properties[kCGImagePropertyOrientation] as? Int, orientation >= 5 {
            swap(&width, &height)
        }
        let dpi = properties[kCGImagePropertyDPIWidth] as? CGFloat ?? 72
        let scale = dpi > 0 ? 72 / dpi : 1

        let maxSide = max(width, height) * min(1, Self.maxPixelWidth / width)
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: Int(maxSide.rounded(.up)),
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        self = .bitmap(image, naturalSize: CGSize(width: width * scale, height: height * scale))
    }

    /// Bytes in memory, roughly, for the cache's limit.
    var cost: Int {
        switch self {
        case .bitmap(let image, _): image.bytesPerRow * image.height
        // `NSImage` decodes these when it draws them, so their size on disk is the best guess there is.
        case .data(let data, _): data.count
        }
    }
}

private extension LoadedImage {
    init?(_ decoded: DecodedImage) {
        switch decoded {
        case .bitmap(let bitmap, let naturalSize):
            self.init(image: NSImage(cgImage: bitmap, size: naturalSize), naturalSize: naturalSize, isAnimated: false)
        case .data(let data, let isAnimated):
            guard let image = NSImage(data: data), image.size.width > 0, image.size.height > 0 else { return nil }
            self.init(image: image, naturalSize: image.size, isAnimated: isAnimated)
        }
    }
}

extension URL {
    var isInsecureWebAddress: Bool { scheme?.lowercased() == "http" }
    var isDataURI: Bool { scheme?.lowercased() == "data" }
}
