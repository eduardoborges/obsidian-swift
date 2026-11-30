import Foundation

/// What a link points to inside a file, after the `#`: a heading, a heading under other headings, or a block.
public enum LinkSubpath: Hashable, Sendable {
    /// `[[Note#Plan#Week 1]]` is `["Plan", "Week 1"]`: the heading Week 1 under Plan. The last one is the
    /// heading the link points to.
    case headings([String])
    /// `[[Note#^summary]]` is `summary`, without the `^`.
    case block(String)

    /// Reads what follows the first `#`, such as `Plan#Week 1` or `^summary`. Nil when that names nothing,
    /// as in `[[Note#]]`.
    public init?(_ text: some StringProtocol) {
        let parts = text.split(separator: "#")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard let last = parts.last else { return nil }
        if last.hasPrefix("^") {
            let id = last.dropFirst().trimmingCharacters(in: .whitespaces)
            guard !id.isEmpty else { return nil }
            self = .block(id)
        } else {
            self = .headings(parts)
        }
    }

    /// `Plan › Week 1`, or `^summary`.
    public var displayText: String {
        switch self {
        case .headings(let headings): headings.joined(separator: " › ")
        case .block(let id): "^" + id
        }
    }
}

extension WikiLink {
    /// The heading path or block that `heading` names.
    public var subpath: LinkSubpath? {
        heading.flatMap(LinkSubpath.init)
    }
}
