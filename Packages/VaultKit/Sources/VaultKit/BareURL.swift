import Foundation

/// A web address written as plain text, like `https://x.com/a` or `www.x.com`. GFM turns these into links,
/// and so does Obsidian.
public struct BareURL: Equatable, Hashable, Sendable {
    /// As the note writes it.
    public let text: String

    public init(_ text: String) {
        self.text = text
    }

    /// Where the link goes. GFM puts `http://` in front of a `www.` address.
    public var destination: String {
        text.hasPrefix("www.") ? "http://" + text : text
    }
}

extension BareURL {
    /// Every bare URL in `text`, by GFM's extended autolink rules as cmark-gfm's `autolink.c` applies them, except
    /// that a domain ends before any `_` that closes it, as in `_https://x.com_`. It doesn't know about code, HTML or
    /// Markdown links; the caller leaves those out.
    static func matches(in text: String) -> [InlineMatch] {
        let scalars = text.unicodeScalars
        var matches: [InlineMatch] = []
        var previous: Unicode.Scalar?
        var index = scalars.startIndex
        while index < scalars.endIndex {
            let scalar = scalars[index]
            if scalar == "h" || scalar == "H" || scalar == "f" || scalar == "F" || scalar == "w",
               let end = urlEnd(in: scalars, at: index, after: previous) {
                matches.append(InlineMatch(range: index..<end, kind: .url(BareURL(String(scalars[index..<end])))))
                previous = scalars[scalars.index(before: end)]
                index = end
                continue
            }
            previous = scalar
            index = scalars.index(after: index)
        }
        return matches
    }

    /// The part of the URL that `match` found which reading view links. The editor scans the raw note, where a URL
    /// can run into syntax that reading view never sees as text: `blocked` holds the code, comments, HTML and
    /// Markdown links around it, and in a table row a `|` ends the cell. Nil when the URL starts inside one of
    /// those, or when nothing of it is left.
    static func linkedRange(of match: InlineMatch, in text: String, blocked: [Range<String.Index>], inTableRow: Bool) -> Range<String.Index>? {
        let start = match.range.lowerBound
        var limit = match.range.upperBound
        for range in blocked where range.overlaps(match.range) {
            guard range.lowerBound > start else { return nil }
            limit = min(limit, range.lowerBound)
        }
        if inTableRow, let pipe = text.unicodeScalars[start..<limit].firstIndex(of: "|") {
            limit = pipe
        }
        guard limit < match.range.upperBound else { return match.range }
        return urlEnd(in: text.unicodeScalars, at: start, after: nil, limit: limit).map { start..<$0 }
    }

    /// Where the URL that starts at `start` ends, before `limit` if there's one, or nil when none starts there.
    private static func urlEnd(in scalars: String.UnicodeScalarView, at start: String.Index, after previous: Unicode.Scalar?, limit: String.Index? = nil) -> String.Index? {
        let limit = limit ?? scalars.endIndex
        let hostStart: String.Index
        if let afterScheme = schemeEnd(in: scalars, at: start) {
            // A scheme can't be the end of a longer word: `xhttps://` isn't a link.
            guard previous.map({ !$0.properties.isAlphabetic && $0.properties.numericType == nil }) ?? true,
                  afterScheme < scalars.endIndex, isHostCharacter(scalars[afterScheme]) else { return nil }
            hostStart = afterScheme
        } else if hasPrefix("www.", in: scalars, at: start, ignoringCase: false) {
            guard previous.map({ $0.properties.isWhitespace || "*_~(".unicodeScalars.contains($0) }) ?? true else { return nil }
            hostStart = start
        } else {
            return nil
        }

        guard let hostEnd = domainEnd(in: scalars, from: hostStart), hostEnd <= limit,
              hostStart != start || scalars.distance(from: start, to: hostEnd) > 4 else { return nil }

        var end = hostEnd
        while end < limit, !scalars[end].properties.isWhitespace, scalars[end] != "<" {
            end = scalars.index(after: end)
        }
        end = trimmingTrailingPunctuation(in: scalars, from: start, to: end)
        // What's left has to reach past the scheme, or past `www.`.
        return end > (hostStart == start ? scalars.index(start, offsetBy: 4) : hostStart) ? end : nil
    }

    /// Past `http://`, `https://` or `ftp://`, in any case.
    private static func schemeEnd(in scalars: String.UnicodeScalarView, at start: String.Index) -> String.Index? {
        for scheme in ["http://", "https://", "ftp://"] where hasPrefix(scheme, in: scalars, at: start, ignoringCase: true) {
            return scalars.index(start, offsetBy: scheme.unicodeScalars.count)
        }
        return nil
    }

    /// The end of the domain from `start`: segments of letters, digits, `-` and `_` split by dots. Nil when
    /// an underscore sits in one of the last two segments, which a host name can't have.
    private static func domainEnd(in scalars: String.UnicodeScalarView, from start: String.Index) -> String.Index? {
        var index = start
        var periods = 0
        var underscoresBefore = 0
        var underscores = 0
        while index < scalars.endIndex {
            let scalar = scalars[index]
            if scalar == "_" {
                underscores += 1
            } else if scalar == "." {
                underscoresBefore = underscores
                underscores = 0
                periods += 1
            } else if scalar != "-", !isHostCharacter(scalar) {
                break
            }
            index = scalars.index(after: index)
        }
        // A host can't end in `_`, so those are emphasis closing around the URL, as in `_https://x.com_`.
        while index > start, scalars[scalars.index(before: index)] == "_" {
            index = scalars.index(before: index)
            underscores -= 1
        }
        // cmark-gfm lets underscores through in a very long domain, so its check stays linear.
        if underscoresBefore + underscores > 0, periods <= 10 { return nil }
        return index > start ? index : nil
    }

    /// Drops what GFM leaves off the end of a link: `?!.,:*_~'"`, a `)` with no `(` to match, and `;` or a
    /// whole entity like `&amp;`.
    private static func trimmingTrailingPunctuation(in scalars: String.UnicodeScalarView, from start: String.Index, to end: String.Index) -> String.Index {
        var opening = 0
        var closing = 0
        for scalar in scalars[start..<end] {
            if scalar == "(" { opening += 1 } else if scalar == ")" { closing += 1 }
        }

        var end = end
        while end > start {
            let last = scalars.index(before: end)
            switch scalars[last] {
            case ")":
                guard closing > opening else { return end }
                closing -= 1
                end = last
            case "?", "!", ".", ",", ":", "*", "_", "~", "'", "\"":
                end = last
            case ";":
                var entityStart = last
                while entityStart > start, scalars[scalars.index(before: entityStart)].isASCIILetterOrDigit {
                    entityStart = scalars.index(before: entityStart)
                }
                if entityStart < last, entityStart > start, scalars[scalars.index(before: entityStart)] == "&" {
                    end = scalars.index(before: entityStart)
                } else {
                    end = last
                }
            default:
                return end
            }
        }
        return end
    }

    /// A letter or digit, or any other character that isn't whitespace or punctuation.
    private static func isHostCharacter(_ scalar: Unicode.Scalar) -> Bool {
        if scalar.isASCII { return scalar.isASCIILetterOrDigit }
        switch scalar.properties.generalCategory {
        case .connectorPunctuation, .dashPunctuation, .openPunctuation, .closePunctuation,
             .initialPunctuation, .finalPunctuation, .otherPunctuation:
            return false
        default:
            return !scalar.properties.isWhitespace
        }
    }

    private static func hasPrefix(_ prefix: String, in scalars: String.UnicodeScalarView, at start: String.Index, ignoringCase: Bool) -> Bool {
        var index = start
        for expected in prefix.unicodeScalars {
            guard index < scalars.endIndex else { return false }
            let scalar = scalars[index]
            let matches = ignoringCase ? scalar.asciiLowercased == expected : scalar == expected
            guard matches else { return false }
            index = scalars.index(after: index)
        }
        return true
    }
}

private extension Unicode.Scalar {
    var isASCIILetterOrDigit: Bool {
        isASCII && (("a"..."z").contains(self) || ("A"..."Z").contains(self) || ("0"..."9").contains(self))
    }

    var asciiLowercased: Unicode.Scalar {
        ("A"..."Z").contains(self) ? Unicode.Scalar(value + 32)! : self
    }
}
