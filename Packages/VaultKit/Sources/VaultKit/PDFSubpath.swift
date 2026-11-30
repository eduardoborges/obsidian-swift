import Foundation

/// What a link to a PDF asks for after its `#`. `page=3` opens page 3, `height=400` makes an embed 400 points
/// tall, and `&` joins them, as in `![[Laudo.pdf#page=3&height=400]]`. The links Obsidian's PDF viewer copies
/// also hold `selection=` or `annotation=`, and those open their page and nothing more.
public struct PDFSubpath: Hashable, Sendable {
    /// One-based, as links count pages.
    public var page: Int?
    /// In points.
    public var height: Int?

    public init(page: Int? = nil, height: Int? = nil) {
        self.page = page
        self.height = height
    }

    /// Reads `page=3&height=400`, with or without its `#`. A part it doesn't know, or a value that doesn't start
    /// with a positive whole number, is skipped, so `page=3&selection=4,0,4,12` still opens page 3. When a key
    /// repeats, the first one counts.
    public init(_ text: some StringProtocol) {
        for part in String(text).split(whereSeparator: { $0 == "&" || $0 == "#" }) {
            let (key, value) = part.splitOnce("=")
            guard let value, let number = Self.leadingNumber(of: value), number > 0 else { continue }
            switch key.trimmingCharacters(in: .whitespaces).lowercased() {
            case "page" where page == nil: page = number
            case "height" where height == nil: height = number
            default: break
            }
        }
    }

    /// The whole number a value starts with, read the way Obsidian's `parseInt` reads it: `400px` is 400 and
    /// `2.5` is 2.
    private static func leadingNumber(of value: Substring) -> Int? {
        let value = value.drop(while: \.isWhitespace)
        let sign = value.first == "-" || value.first == "+" ? value.prefix(1) : ""
        let digits = value.dropFirst(sign.count).prefix { $0.isASCII && $0.isNumber }
        return Int(sign + digits)
    }

    /// A link's subpath as navigation carries it. `page=3&height=400` has no `#` in it, so it reads as one heading.
    public init(_ subpath: LinkSubpath?) {
        switch subpath {
        case .headings(let parts): self.init(parts.joined(separator: "&"))
        case .block, nil: self.init()
        }
    }

    /// `page=3`, `height=400` or `page=3&height=400`, for the part of a link after `#`. Empty when it holds
    /// neither.
    public var text: String {
        [page.map { "page=\($0)" }, height.map { "height=\($0)" }].compactMap(\.self).joined(separator: "&")
    }
}

extension LinkFormatter {
    /// The link Obsidian's Copy Link to Page writes, shown as the file's name and the page:
    /// `[[Manual.pdf#page=3|Manual, page 3]]`, or `[Manual, page 3](Manual.pdf#page=3)` with Markdown links.
    public func link(toPage page: Int, of file: VaultItem, from sourcePath: String) -> String {
        let name = file.url.deletingPathExtension().lastPathComponent
        return link(to: file, from: sourcePath, subpath: PDFSubpath(page: page).text, alias: "\(name), page \(page)")
    }
}

/// The Match Case, Whole Words and Match Diacritics choices of a PDF's find bar. All three start off, as in
/// Obsidian's PDF viewer, so `cafe` finds `Café`.
public struct PDFFindOptions: Hashable, Sendable {
    public var matchesCase = false
    public var matchesWholeWords = false
    public var matchesDiacritics = false

    public init(matchesCase: Bool = false, matchesWholeWords: Bool = false, matchesDiacritics: Bool = false) {
        self.matchesCase = matchesCase
        self.matchesWholeWords = matchesWholeWords
        self.matchesDiacritics = matchesDiacritics
    }

    /// For `PDFDocument`'s find. It has no option for whole words, which `keeps(_:in:)` checks instead.
    public var compareOptions: NSString.CompareOptions {
        var options: NSString.CompareOptions = []
        if !matchesCase { options.insert(.caseInsensitive) }
        if !matchesDiacritics { options.insert(.diacriticInsensitive) }
        return options
    }

    /// Every match of `query` in a page's `text`, in order, without overlaps. Empty for an empty query.
    public func ranges(of query: String, in text: NSString) -> [NSRange] {
        guard !query.isEmpty else { return [] }
        var ranges: [NSRange] = []
        var searched = NSRange(location: 0, length: text.length)
        while searched.length > 0 {
            let found = text.range(of: query, options: compareOptions, range: searched)
            guard found.location != NSNotFound, found.length > 0 else { break }
            let resume: Int
            if keeps(found, in: text) {
                ranges.append(found)
                resume = NSMaxRange(found)
            } else {
                // A match that isn't a whole word can hide one that starts inside it, as `ab ab` in `xab ab ab`.
                resume = NSMaxRange(text.rangeOfComposedCharacterSequence(at: found.location))
            }
            searched = NSRange(location: resume, length: text.length - resume)
        }
        return ranges
    }

    /// Whether a match at `range` of a page's `text` counts. With Whole Words on, a match that starts or ends
    /// with a letter or digit can't have another one right next to it, so `café` doesn't match inside
    /// `cafeteria`. A match that starts or ends with punctuation needs no boundary there.
    public func keeps(_ range: NSRange, in text: NSString) -> Bool {
        guard matchesWholeWords, range.length > 0, NSMaxRange(range) <= text.length else { return true }
        let first = text.rangeOfComposedCharacterSequence(at: range.location)
        let last = text.rangeOfComposedCharacterSequence(at: NSMaxRange(range) - 1)
        if Self.isWordCharacter(first, in: text), range.location > 0,
           Self.isWordCharacter(text.rangeOfComposedCharacterSequence(at: range.location - 1), in: text) {
            return false
        }
        if Self.isWordCharacter(last, in: text), NSMaxRange(range) < text.length,
           Self.isWordCharacter(text.rangeOfComposedCharacterSequence(at: NSMaxRange(range)), in: text) {
            return false
        }
        return true
    }

    private static func isWordCharacter(_ range: NSRange, in text: NSString) -> Bool {
        guard let scalar = text.substring(with: range).unicodeScalars.first else { return false }
        return CharacterSet.alphanumerics.contains(scalar)
    }
}
