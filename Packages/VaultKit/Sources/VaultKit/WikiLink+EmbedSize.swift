import CoreGraphics

/// The size an image embed asks for: `|300` sets the width and keeps the image's ratio, `|640x480` sets both.
public struct EmbedSize: Hashable, Sendable {
    public let width: Int
    public let height: Int?

    public init(width: Int, height: Int? = nil) {
        self.width = width
        self.height = height
    }

    /// `300` or `640x480`, and nothing else.
    public init?(_ text: some StringProtocol) {
        let parts = text.split(separator: "x", omittingEmptySubsequences: false)
        guard parts.count <= 2,
              parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isASCIIDigit) }),
              let width = Int(parts[0]), width > 0 else { return nil }
        if parts.count == 2 {
            guard let height = Int(parts[1]), height > 0 else { return nil }
            self.init(width: width, height: height)
        } else {
            self.init(width: width)
        }
    }

    /// How big to draw an image whose own size is `natural`, no wider than `maxWidth`. Without a size the
    /// image keeps its own width. A width alone keeps the image's ratio, and both sides shrink together.
    public static func displaySize(natural: CGSize, requested: EmbedSize?, maxWidth: CGFloat) -> CGSize {
        let ratio = natural.width > 0 && natural.height > 0 ? natural.height / natural.width : 1
        guard let requested else {
            let width = min(natural.width, maxWidth)
            return CGSize(width: width, height: width * ratio)
        }
        let width = CGFloat(requested.width)
        let height = requested.height.map(CGFloat.init) ?? width * ratio
        let scale = min(1, maxWidth / width)
        return CGSize(width: width * scale, height: height * scale)
    }
}

extension WikiLink {
    /// On an image embed, an alias of digits is a size rather than text to show: `![[chart.png|300]]`.
    public var size: EmbedSize? {
        guard isEmbed, let alias, EmbedKind(linkTarget: target) == .image else { return nil }
        return EmbedSize(alias)
    }
}

private extension Character {
    var isASCIIDigit: Bool { isASCII && isNumber }
}
