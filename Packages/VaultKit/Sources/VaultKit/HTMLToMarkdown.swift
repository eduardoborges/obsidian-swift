import Foundation

/// Obsidian's Convert pasted HTML to Markdown. Obsidian cleans the HTML with DOMPurify and turns it into Markdown with
/// Turndown 7.2 and its own options and rules, and this does the same. Headings are ATX, `-` bullets nest four spaces,
/// code is fenced with its `language-` class as the language, and styles come out as `_italic_`, `**bold**`,
/// `~~struck~~` and `==highlighted==`. Links and images are inline. Tasks and tables are written out too, with an
/// empty header row for a table that has none. `<br>` ends its line with two spaces. Scripts, styles and titles go
/// with their text, and any other tag leaves its text behind. Nothing is escaped, as in Obsidian, so text that reads
/// as Markdown pastes as Markdown.
public enum HTMLToMarkdown {
    public static func markdown(fromHTML html: String) -> String {
        let root = HTMLParser.parse(html)
        sanitize(root)
        return Turndown().markdown(from: root)
    }

    /// What Paste puts in for HTML on the pasteboard. Nil when the paste should go on as if the HTML weren't there:
    /// when it's Obsidian's own copy of a note, whose text comes along as plain text, when it's only the `<img>` a
    /// browser puts next to a copied picture, or when nothing in it turns into Markdown.
    public static func pasted(_ html: String, plainText: String?, hasPicture: Bool) -> String? {
        if html.contains("<!-- obsidian -->"), plainText?.isEmpty == false {
            return nil
        }
        let root = HTMLParser.parse(html)
        sanitize(root)
        if hasPicture, isLoneImage(root) {
            return nil
        }
        let markdown = Turndown().markdown(from: root)
        return markdown.isEmpty ? nil : markdown
    }

    // MARK: Cleaning

    /// Elements Obsidian's DOMPurify settings remove with everything inside them, plus the empty ones it removes.
    /// Left in, those would count when white space and blank elements are worked out.
    private static let removedElements: Set<String> = [
        "script", "style", "title", "noscript", "template", "noembed", "noframes", "xmp", "plaintext",
        "meta", "link", "base", "basefont", "bgsound", "keygen", "frame", "param", "embed", "command",
    ]
    /// Elements whose `src` may be a `data:` address.
    private static let dataAddressElements: Set<String> = ["img", "audio", "video", "source", "track"]

    /// Takes out what DOMPurify takes out under Obsidian's settings, where that changes the Markdown: the elements
    /// above, an `iframe` whose text looks like markup, links and sources that run a script, `data:` addresses
    /// outside media, and attribute values that could close a comment or a raw text element. Like DOMPurify, it
    /// trims the spaces around every attribute value except `value`.
    private static func sanitize(_ node: HTMLNode) {
        node.removeChildren { child in
            child.isElement && (removedElements.contains(child.name)
                || child.name == "iframe" && child.textContent.contains(markupInText))
        }
        for child in node.children where child.isElement {
            for (name, value) in child.attributes {
                let value = name == "value" ? value : value.trimmingJSWhitespace
                let isAddress = name == "href" || name == "src"
                if value.contains(markupInAttribute) || isAddress && !isAllowed(value, as: name, on: child.name) {
                    child.attributes[name] = nil
                } else {
                    child.attributes[name] = value
                }
            }
            sanitize(child)
        }
    }

    nonisolated(unsafe) private static let markupInText = /<[\/A-Za-z0-9_!]/
    nonisolated(unsafe) private static let markupInAttribute =
        /((--!?|\])>)|<\/(style|script|title|xmp|textarea|noscript|iframe|noembed|noframes)/.ignoresCase()

    /// DOMPurify's test for an address, with unknown schemes allowed, as Obsidian sets it.
    private static func isAllowed(_ address: String, as attribute: String, on element: String) -> Bool {
        let compact = String(address.unicodeScalars.filter { !isAddressSpace($0) })
        if compact.prefixMatch(of: knownSafeAddress) != nil {
            return true
        }
        if attribute == "src", address.hasPrefix("data:"), dataAddressElements.contains(element) {
            return true
        }
        return compact.prefixMatch(of: scriptOrDataAddress) == nil || address.isEmpty
    }

    nonisolated(unsafe) private static let knownSafeAddress =
        /(?:(?:(?:f|ht)tps?|mailto|tel|callto|sms|cid|xmpp|matrix):|[^a-z]|[a-z+.\-]+(?:[^a-z+.\-:]|$))/.ignoresCase()
    nonisolated(unsafe) private static let scriptOrDataAddress = /(?:\w+script|data):/.ignoresCase()

    private static func isAddressSpace(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0...0x20, 0xA0, 0x1680, 0x180E, 0x2000...0x2029, 0x205F, 0x3000: true
        default: false
        }
    }

    /// Whether the HTML is a single `<img>` with attributes and nothing else but white space, which Obsidian leaves
    /// to the picture that came with it.
    private static func isLoneImage(_ root: HTMLNode) -> Bool {
        let elements = root.children.filter(\.isElement)
        guard elements.count == 1, let image = elements.first, image.name == "img", !image.attributes.isEmpty else {
            return false
        }
        // A no-break space would show as `&nbsp;` in the markup Obsidian checks.
        return root.children.allSatisfy { $0.isElement || $0.text.unicodeScalars.allSatisfy { $0.isJSWhitespace && $0 != "\u{A0}" } }
    }
}

/// Turndown 7.2 with the options and rules Obsidian 1.15 gives it.
private final class Turndown {
    func markdown(from root: HTMLNode) -> String {
        collapseWhitespace(in: root)
        let output = process(root).unicodeScalars
        // Line breaks and tabs come off the start, and any white space off the end.
        let start = output.firstIndex { !["\t", "\r", "\n"].contains($0) } ?? output.endIndex
        let end = output.lastIndex { !$0.isJSWhitespace }.map(output.index(after:)) ?? output.endIndex
        return start < end ? String(output[start..<end]) : ""
    }

    // MARK: White space

    /// Collapses runs of white space the way a browser shows them, and drops the white space around blocks, as
    /// Turndown does before it converts anything. `pre` keeps its white space.
    private func collapseWhitespace(in root: HTMLNode) {
        var previousText: HTMLNode?
        var keepsLeadingSpace = false

        func visit(_ element: HTMLNode) {
            if Self.isBlock(element) || element.name == "br" {
                previousText?.text.dropTrailingSpace()
                previousText = nil
                keepsLeadingSpace = false
            } else if Self.voidElements.contains(element.name) || element.name == "pre" {
                previousText = nil
                keepsLeadingSpace = true
            } else if previousText != nil {
                keepsLeadingSpace = false
            }
        }

        func walk(_ parent: HTMLNode) {
            var emptied: Set<ObjectIdentifier> = []
            for child in parent.children {
                if child.isText {
                    var text = Self.collapsingSpaces(child.text)
                    let followsSpace = previousText.map { $0.text.unicodeScalars.last == " " } ?? true
                    if followsSpace, !keepsLeadingSpace, text.unicodeScalars.first == " " {
                        text.unicodeScalars.removeFirst()
                    }
                    guard !text.isEmpty else {
                        emptied.insert(ObjectIdentifier(child))
                        continue
                    }
                    child.text = text
                    previousText = child
                } else {
                    // The walk counts an element once when it reaches it and again when it leaves it.
                    visit(child)
                    if child.name != "pre", !child.children.isEmpty {
                        walk(child)
                        visit(child)
                    }
                }
            }
            if !emptied.isEmpty {
                parent.removeChildren { emptied.contains(ObjectIdentifier($0)) }
            }
        }

        walk(root)
        if let last = previousText {
            last.text.dropTrailingSpace()
            if last.text.isEmpty {
                last.parent?.removeChildren { $0 === last }
            }
        }
    }

    /// Runs of spaces, tabs and line breaks as one space.
    private static func collapsingSpaces(_ text: String) -> String {
        var result = ""
        result.reserveCapacity(text.utf8.count)
        var inRun = false
        for scalar in text.unicodeScalars {
            if scalar == " " || scalar == "\t" || scalar == "\n" || scalar == "\r" {
                if !inRun { result.unicodeScalars.append(" ") }
                inRun = true
            } else {
                result.unicodeScalars.append(scalar)
                inRun = false
            }
        }
        return result
    }

    // MARK: Text inside an element

    /// Calls `body` with each run of text inside `node`, from the first or the last, until it returns false, and
    /// returns false when `body` stopped it. Turndown reads these from the element's `textContent`, which would copy
    /// a whole branch's text for every element in it.
    @discardableResult
    private static func visitTexts(in node: HTMLNode, fromEnd: Bool, _ body: (String) -> Bool) -> Bool {
        let children = node.children
        for offset in children.indices {
            let child = children[fromEnd ? children.count - 1 - offset : offset]
            if child.isText ? !body(child.text) : !visitTexts(in: child, fromEnd: fromEnd, body) {
                return false
            }
        }
        return true
    }

    /// The white space the text inside `node` starts with, and whether the text is all white space.
    private static func leadingWhitespace(of node: HTMLNode) -> (scalars: [Unicode.Scalar], isAll: Bool) {
        var scalars: [Unicode.Scalar] = []
        let isAll = visitTexts(in: node, fromEnd: false) { text in
            for scalar in text.unicodeScalars {
                guard scalar.isJSWhitespace else { return false }
                scalars.append(scalar)
            }
            return true
        }
        return (scalars, isAll)
    }

    /// The white space the text inside `node` ends with.
    private static func trailingWhitespace(of node: HTMLNode) -> [Unicode.Scalar] {
        var scalars: [Unicode.Scalar] = []
        visitTexts(in: node, fromEnd: true) { text in
            for scalar in text.unicodeScalars.reversed() {
                guard scalar.isJSWhitespace else { return false }
                scalars.append(scalar)
            }
            return true
        }
        return scalars.reversed()
    }

    /// The first or the last character of the text inside `node`, or of the text node itself.
    private static func edgeScalar(of node: HTMLNode, last: Bool) -> Unicode.Scalar? {
        if node.isText {
            return last ? node.text.unicodeScalars.last : node.text.unicodeScalars.first
        }
        var edge: Unicode.Scalar?
        visitTexts(in: node, fromEnd: last) { text in
            edge = last ? text.unicodeScalars.last : text.unicodeScalars.first
            return edge == nil
        }
        return edge
    }

    // MARK: Converting

    private func process(_ node: HTMLNode) -> String {
        var output = ""
        for child in node.children {
            Self.join(child.isText ? child.text : replacement(for: child), to: &output)
        }
        return output
    }

    /// Adds `replacement` after `output`, with the larger of their two line break runs between them, at most two.
    private static func join(_ replacement: String, to output: inout String) {
        var trailing = 0
        while output.utf8.last == UInt8(ascii: "\n") {
            output.unicodeScalars.removeLast()
            trailing += 1
        }
        let leading = replacement.utf8.prefix { $0 == UInt8(ascii: "\n") }.count
        output += String(repeating: "\n", count: min(2, max(trailing, leading)))
        output += replacement[replacement.utf8.index(replacement.startIndex, offsetBy: leading)...]
    }

    private func replacement(for element: HTMLNode) -> String {
        let content = process(element)
        let (leading, trailing) = flankingWhitespace(of: element)
        let trimmed = leading.isEmpty && trailing.isEmpty ? content : content.trimmingJSWhitespace
        return leading + markdown(for: element, content: trimmed) + trailing
    }

    private func markdown(for element: HTMLNode, content: String) -> String {
        if isBlank(element) {
            return Self.isBlock(element) ? "\n\n" : ""
        }
        switch element.name {
        case "thead", "tbody", "tfoot":
            return content
        case "table":
            return table(element, content: content)
        case "tr":
            return tableRow(element, content: content)
        case "th", "td":
            return tableCell(element, content: content)
        case "input" where element.attributes["type"]?.lowercased() == "checkbox" && element.parent?.name == "li":
            return element.attributes["checked"] != nil ? "[x] " : "[ ] "
        case "li":
            return listItem(element, content: content)
        case "div" where element.firstChild?.name == "pre" && highlightedLanguage(of: element) != nil:
            let code = element.firstChild?.textContent ?? ""
            return "\n\n```" + (highlightedLanguage(of: element) ?? "") + "\n" + code + "\n```\n\n"
        case "img":
            return image(element)
        case "a" where element.attributes["href"]?.isEmpty == false:
            return link(element, content: content)
        case "mark":
            return "==" + content + "=="
        case "del", "s":
            return "~~" + content + "~~"
        case "p":
            return "\n\n" + content + "\n\n"
        case "br":
            return "  \n"
        case "h1", "h2", "h3", "h4", "h5", "h6":
            let level = Int(element.name.dropFirst()) ?? 1
            return "\n\n" + String(repeating: "#", count: level) + " " + content + "\n\n"
        case "blockquote":
            let lines = content.replacing(/^\n+|\n+$/, with: "").split(separator: "\n", omittingEmptySubsequences: false)
            return "\n\n" + lines.map { "> " + $0 }.joined(separator: "\n") + "\n\n"
        case "ul", "ol":
            if let parent = element.parent, parent.name == "li", parent.elementChildren.last === element {
                return "\n" + content
            }
            return "\n\n" + content + "\n\n"
        case "pre" where element.firstChild?.name == "code":
            return fencedCode(element)
        case "hr":
            return "\n\n---\n\n"
        case "em", "i":
            return content.trimmingJSWhitespace.isEmpty ? "" : "_" + content + "_"
        case "strong", "b":
            return content.trimmingJSWhitespace.isEmpty ? "" : "**" + content + "**"
        case "code" where !(element.parent?.name == "pre" && element.previousSibling == nil && element.nextSibling == nil):
            return inlineCode(content)
        default:
            return Self.isBlock(element) ? "\n\n" + content + "\n\n" : content
        }
    }

    // MARK: Rules

    private func listItem(_ item: HTMLNode, content: String) -> String {
        var text = content.replacing(/^\n+/, with: "").replacing(/\n+$/, with: "\n").replacing("\n", with: "\n    ")
        var marker = "- "
        if let list = item.parent, list.name == "ol" {
            let position = list.elementChildren.firstIndex { $0 === item } ?? 0
            let start = list.attributes["start"].flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
            marker = "\(start.map { $0 + position } ?? position + 1). "
        }
        if item.nextSibling != nil, !text.hasSuffix("\n") {
            text += "\n"
        }
        return marker + text
    }

    private func fencedCode(_ pre: HTMLNode) -> String {
        guard let code = pre.firstChild else { return "" }
        let language = (code.attributes["class"] ?? "").firstMatch(of: /language-(\S+)/).map { String($0.output.1) } ?? ""
        let text = code.textContent
        var fenceSize = 3
        for match in text.matches(of: /^`{3,}/.anchorsMatchLineEndings()) where match.output.count >= fenceSize {
            fenceSize = match.output.count + 1
        }
        let fence = String(repeating: "`", count: fenceSize)
        let body = text.unicodeScalars.last == "\n" ? String(text.unicodeScalars.dropLast()) : text
        return "\n\n" + fence + language + "\n" + body + "\n" + fence + "\n\n"
    }

    /// The language of a code block in the markup GitHub used to give highlighted code.
    private func highlightedLanguage(of element: HTMLNode) -> String? {
        (element.attributes["class"] ?? "").firstMatch(of: /highlight-(?:text|source)-([a-z0-9]+)/).map { String($0.output.1) }
    }

    private func inlineCode(_ content: String) -> String {
        guard !content.isEmpty else { return "" }
        let code = content.replacing(/\r?\n|\r/, with: " ")
        let padded = code.hasPrefix("`") || code.hasSuffix("`") || code.wholeMatch(of: /\ .*?[^ ].*\ /) != nil
        let runs = Set(code.matches(of: /`+/).map(\.output.count))
        var delimiter = 1
        while runs.contains(delimiter) {
            delimiter += 1
        }
        let fence = String(repeating: "`", count: delimiter)
        let space = padded ? " " : ""
        return fence + space + code + space + fence
    }

    private func link(_ anchor: HTMLNode, content: String) -> String {
        let address = Self.markdownAddress(anchor.attributes["href"] ?? "")
        return "[" + content + "](" + address + Self.title(anchor) + ")"
    }

    private func image(_ image: HTMLNode) -> String {
        let source = Self.markdownAddress(image.attributes["src"] ?? "")
        guard !source.isEmpty else { return "" }
        return "![" + Self.collapsingLineBreaks(image.attributes["alt"]) + "](" + source + Self.title(image) + ")"
    }

    /// Spaces as `%20`, and parentheses escaped.
    private static func markdownAddress(_ address: String) -> String {
        address.replacing(" ", with: "%20").replacing(/[()]/) { "\\" + $0.output }
    }

    private static func title(_ element: HTMLNode) -> String {
        let title = collapsingLineBreaks(element.attributes["title"])
        return title.isEmpty ? "" : " \"" + title.replacing("\"", with: "\\\"") + "\""
    }

    private static func collapsingLineBreaks(_ text: String?) -> String {
        (text ?? "").replacing(/(?:\n+\s*)+/, with: "\n")
    }

    // MARK: Tables

    private func table(_ table: HTMLNode, content: String) -> String {
        var content = content
        if let first = Self.rows(of: table).first, !isHeadingRow(first) {
            let cells = Self.cells(of: first)
            let columns = cells.count + cells.map(Self.extraColumns).reduce(0, +)
            content = "|" + String(repeating: "   |", count: columns) + "\n|" + String(repeating: "---|", count: columns) + "\n"
                + content.replacing(/^[\r\n]+/, with: "")
        }
        return "\n\n" + content.replacing(/[\r\n]+/, with: "\n") + "\n\n"
    }

    private func tableRow(_ row: HTMLNode, content: String) -> String {
        guard isHeadingRow(row) else { return "\n" + content }
        var border = ""
        for (index, cell) in Self.cells(of: row).enumerated() {
            let marker = switch (cell.attributes["align"] ?? "").lowercased() {
            case "left": ":--"
            case "right": "--:"
            case "center": ":-:"
            default: "---"
            }
            border += (index == 0 ? "|" : "") + marker + "|" + String(repeating: marker + "|", count: Self.extraColumns(of: cell))
        }
        return "\n" + content + (border.isEmpty ? "" : "\n" + border)
    }

    private func tableCell(_ cell: HTMLNode, content: String) -> String {
        let text = content.trimmingJSWhitespace.replacing(/\|+/, with: "\\|").replacing(/\n\r?/, with: "<br>")
        return (cell.index == 0 ? "|" : "") + text + "|" + String(repeating: "   |", count: Self.extraColumns(of: cell))
    }

    /// A row in `thead`, or the first row of a table or of its first body, when all its cells are `th`.
    private func isHeadingRow(_ row: HTMLNode) -> Bool {
        guard let parent = row.parent else { return false }
        if parent.name == "thead" { return true }
        guard parent.firstChild === row, row.children.allSatisfy({ $0.name == "th" }) else { return false }
        if parent.name == "table" { return true }
        guard parent.name == "tbody" else { return false }
        guard let previous = parent.previousSibling else { return true }
        return previous.name == "thead" && Self.leadingWhitespace(of: previous).isAll
    }

    /// The table's rows as the DOM lists them: the head's first, then the body's, then the foot's.
    private static func rows(of table: HTMLNode) -> [HTMLNode] {
        let sections = table.elementChildren
        func rows(in names: Set<String>) -> [HTMLNode] {
            sections.flatMap { section -> [HTMLNode] in
                if names.contains("table"), section.name == "tr" { return [section] }
                return names.contains(section.name) ? section.elementChildren.filter { $0.name == "tr" } : []
            }
        }
        return rows(in: ["thead"]) + rows(in: ["table", "tbody"]) + rows(in: ["tfoot"])
    }

    private static func cells(of row: HTMLNode) -> [HTMLNode] {
        row.elementChildren.filter { $0.name == "td" || $0.name == "th" }
    }

    /// The columns a cell spans past its own, read from `colspan` as JavaScript's `parseInt` reads it.
    private static func extraColumns(of cell: HTMLNode) -> Int {
        guard let span = cell.attributes["colspan"]?.trimmingCharacters(in: .whitespacesAndNewlines)
            .prefixMatch(of: /[+-]?\d+/), let count = Int(span.output) else { return 0 }
        return max(0, count - 1)
    }

    // MARK: Kinds of elements

    private func isBlank(_ element: HTMLNode) -> Bool {
        !Self.voidElements.contains(element.name) && !Self.meaningfulWhenBlank.contains(element.name)
            && Self.leadingWhitespace(of: element).isAll
            && !element.contains(anyOf: Self.voidElements) && !element.contains(anyOf: Self.meaningfulWhenBlank)
    }

    /// The white space Turndown keeps around an inline element, taken from the ends of its text. ASCII white space
    /// goes when the text next to it already has a space on that side.
    private func flankingWhitespace(of element: HTMLNode) -> (leading: String, trailing: String) {
        guard !Self.isBlock(element) else { return ("", "") }
        let isASCIISpace = { (scalar: Unicode.Scalar) in scalar == " " || scalar == "\t" || scalar == "\r" || scalar == "\n" }
        let (leading, isAll) = Self.leadingWhitespace(of: element)
        // Text that's all white space counts as leading.
        let trailing = isAll ? [] : Self.trailingWhitespace(of: element)
        let leadingASCIICount = leading.prefix(while: isASCIISpace).count
        let trailingASCIICount = trailing.reversed().prefix(while: isASCIISpace).count
        func string(_ scalars: some Sequence<Unicode.Scalar>) -> String {
            var string = ""
            string.unicodeScalars.append(contentsOf: scalars)
            return string
        }
        var leadingText = string(leading)
        var trailingText = string(trailing)
        if leadingASCIICount > 0, isFlankedBySpace(element, before: true) {
            leadingText = string(leading.dropFirst(leadingASCIICount))
        }
        if trailingASCIICount > 0, isFlankedBySpace(element, before: false) {
            trailingText = string(trailing.dropLast(trailingASCIICount))
        }
        return (leadingText, trailingText)
    }

    /// Whether the text next to the element, before or after it, already has a space on its side.
    private func isFlankedBySpace(_ element: HTMLNode, before: Bool) -> Bool {
        guard let sibling = before ? element.previousSibling : element.nextSibling,
              sibling.isText || !Self.isBlock(sibling) else { return false }
        return Self.edgeScalar(of: sibling, last: before) == " "
    }

    private static func isBlock(_ element: HTMLNode) -> Bool {
        blockElements.contains(element.name)
    }

    private static let blockElements: Set<String> = [
        "address", "article", "aside", "audio", "blockquote", "body", "canvas", "center", "dd", "dir", "div", "dl",
        "dt", "fieldset", "figcaption", "figure", "footer", "form", "frameset", "h1", "h2", "h3", "h4", "h5", "h6",
        "header", "hgroup", "hr", "html", "isindex", "li", "main", "menu", "nav", "noframes", "noscript", "ol",
        "output", "p", "pre", "section", "table", "tbody", "td", "tfoot", "th", "thead", "tr", "ul",
    ]
    private static let voidElements: Set<String> = [
        "area", "base", "br", "col", "command", "embed", "hr", "img", "input", "keygen", "link", "meta", "param",
        "source", "track", "wbr",
    ]
    /// Elements that still turn into something when they hold no text.
    private static let meaningfulWhenBlank: Set<String> = [
        "a", "table", "thead", "tbody", "tfoot", "th", "td", "iframe", "script", "audio", "video",
    ]
}

private extension String {
    /// Without the white space JavaScript's `trim()` takes off.
    var trimmingJSWhitespace: String {
        let scalars = unicodeScalars
        guard let start = scalars.firstIndex(where: { !$0.isJSWhitespace }),
              let end = scalars.lastIndex(where: { !$0.isJSWhitespace }) else { return "" }
        return String(scalars[start...end])
    }

    mutating func dropTrailingSpace() {
        if unicodeScalars.last == " " {
            unicodeScalars.removeLast()
        }
    }
}

extension Unicode.Scalar {
    /// What JavaScript's `\s` matches.
    var isJSWhitespace: Bool {
        switch value {
        case 0x09...0x0D, 0x20, 0xA0, 0x1680, 0x2000...0x200A, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000, 0xFEFF: true
        default: false
        }
    }
}
