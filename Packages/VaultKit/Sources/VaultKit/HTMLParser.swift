import Foundation

/// An element or a run of text in the tree `HTMLParser` builds.
final class HTMLNode {
    /// The lowercase tag name, or `#text`.
    let name: String
    var attributes: [String: String]
    /// A text node's text, with its character references read.
    var text: String
    private(set) weak var parent: HTMLNode?
    private(set) var children: [HTMLNode] = []
    /// Where it sits among its parent's children.
    private(set) var index = 0

    init(element name: String, attributes: [String: String] = [:]) {
        self.name = name
        self.attributes = attributes
        text = ""
    }

    init(text: String) {
        name = "#text"
        attributes = [:]
        self.text = text
    }

    var isText: Bool { name == "#text" }
    var isElement: Bool { !isText }

    var previousSibling: HTMLNode? {
        guard let parent, index > 0 else { return nil }
        return parent.children[index - 1]
    }

    var nextSibling: HTMLNode? {
        guard let parent, index + 1 < parent.children.count else { return nil }
        return parent.children[index + 1]
    }

    var firstChild: HTMLNode? { children.first }

    /// The child elements, without the text between them.
    var elementChildren: [HTMLNode] { children.filter(\.isElement) }

    /// All the text inside, as the DOM's `textContent` gives it.
    var textContent: String {
        if isText { return text }
        var result = ""
        appendText(to: &result)
        return result
    }

    private func appendText(to result: inout String) {
        for child in children {
            if child.isText {
                result += child.text
            } else {
                child.appendText(to: &result)
            }
        }
    }

    /// Whether any element inside, at any depth, has one of `names`.
    func contains(anyOf names: Set<String>) -> Bool {
        children.contains { $0.isElement && (names.contains($0.name) || $0.contains(anyOf: names)) }
    }

    func append(_ child: HTMLNode) {
        // Text that comes in pieces is one node in the DOM.
        if child.isText, let last = children.last, last.isText {
            last.text += child.text
            return
        }
        child.parent = self
        child.index = children.count
        children.append(child)
    }

    /// Takes out the children `shouldRemove` picks.
    func removeChildren(where shouldRemove: (HTMLNode) -> Bool) {
        children.removeAll { child in
            let removes = shouldRemove(child)
            if removes { child.parent = nil }
            return removes
        }
        for (index, child) in children.enumerated() {
            child.index = index
        }
    }
}

/// Reads HTML as a browser does, closely enough for what browsers and other apps put on the pasteboard. That covers
/// tags that close themselves, end tags HTML lets a page leave out (`p`, `li`, `td`, `tr` and the like), the `tbody`
/// a table gets around its rows, raw text in `script` and `style`, and character references. A tag that doesn't
/// close cleanly is dropped, and so is an end tag with nothing open to close, as in a browser. Formatting tags that
/// cross other elements' ends aren't rebuilt the way browsers rebuild them.
struct HTMLParser {
    /// Parses `html` into a root element that holds its nodes, as `<body>` would.
    static func parse(_ html: String) -> HTMLNode {
        var parser = HTMLParser(html)
        parser.run()
        return parser.root
    }

    private let bytes: [UInt8]
    private var position = 0
    private let root = HTMLNode(element: "#root")
    private var stack: [HTMLNode]
    /// Set right after `<pre>`, `<listing>` and `<textarea>`, whose first line break doesn't count.
    private var dropsLeadingNewline = false

    private init(_ html: String) {
        // Line breaks are all `\n` by the time a browser reads the markup.
        var bytes: [UInt8] = []
        bytes.reserveCapacity(html.utf8.count)
        var afterCarriageReturn = false
        for byte in html.utf8 {
            if byte == .carriageReturn {
                bytes.append(.newline)
            } else if !(byte == .newline && afterCarriageReturn) {
                bytes.append(byte)
            }
            afterCarriageReturn = byte == .carriageReturn
        }
        self.bytes = bytes
        stack = [root]
    }

    private var current: HTMLNode { stack[stack.count - 1] }

    // MARK: Tokens

    private mutating func run() {
        while position < bytes.count {
            let start = position
            if bytes[position] == .lessThan, readMarkup() {
                continue
            }
            // Text runs to the next `<`, and a `<` that starts no markup is text too.
            position = start + 1
            while position < bytes.count, bytes[position] != .lessThan {
                position += 1
            }
            insertText(HTMLEntities.decode(string(start..<position)))
        }
    }

    /// Reads the comment, doctype or tag at `position`. Returns false when the `<` there starts none.
    private mutating func readMarkup() -> Bool {
        let next = byte(at: position + 1)
        if next == .exclamation, starts(with: "<!--", at: position) {
            let bodyStart = position + 4
            if byte(at: bodyStart) == .greaterThan {
                position = bodyStart + 1
            } else if starts(with: "->", at: bodyStart) {
                position = bodyStart + 2
            } else {
                position = find("-->", from: bodyStart).map { $0 + 3 } ?? bytes.count
            }
            dropsLeadingNewline = false
            return true
        }
        if next == .exclamation || next == .question {
            skipPastGreaterThan(from: position + 2)
            dropsLeadingNewline = false
            return true
        }
        if next == .slash {
            guard let afterSlash = byte(at: position + 2) else { return false }
            if afterSlash.isASCIILetter {
                guard let tag = readTag(from: position + 2) else {
                    // A tag cut off by the end of the markup isn't one.
                    position = bytes.count
                    return true
                }
                position = tag.end
                dropsLeadingNewline = false
                endTag(tag.name)
            } else {
                skipPastGreaterThan(from: position + 2)
            }
            return true
        }
        guard let next, next.isASCIILetter else { return false }
        guard let tag = readTag(from: position + 1) else {
            position = bytes.count
            return true
        }
        position = tag.end
        dropsLeadingNewline = false
        startTag(tag.name, attributes: tag.attributes, selfClosing: tag.selfClosing)
        return true
    }

    private struct Tag {
        let name: String
        let attributes: [String: String]
        let selfClosing: Bool
        let end: Int
    }

    /// The tag whose name starts at `start`, read the way a browser's tokenizer does. Nil when the markup ends first.
    private func readTag(from start: Int) -> Tag? {
        var index = start
        while index < bytes.count, !bytes[index].isHTMLSpace, bytes[index] != .slash, bytes[index] != .greaterThan {
            index += 1
        }
        let name = string(start..<index).lowercased()
        var attributes: [String: String] = [:]
        var selfClosing = false
        while true {
            while index < bytes.count, bytes[index].isHTMLSpace {
                index += 1
            }
            guard index < bytes.count else { return nil }
            if bytes[index] == .greaterThan {
                return Tag(name: name, attributes: attributes, selfClosing: selfClosing, end: index + 1)
            }
            if bytes[index] == .slash {
                index += 1
                selfClosing = byte(at: index) == .greaterThan
                continue
            }
            selfClosing = false
            // The first character of a name can be `=`.
            let nameStart = index
            index += 1
            while index < bytes.count, !bytes[index].isHTMLSpace, ![.slash, .greaterThan, .equals].contains(bytes[index]) {
                index += 1
            }
            let attribute = string(nameStart..<index).lowercased()
            while index < bytes.count, bytes[index].isHTMLSpace {
                index += 1
            }
            var value = ""
            if byte(at: index) == .equals {
                index += 1
                while index < bytes.count, bytes[index].isHTMLSpace {
                    index += 1
                }
                if let quote = byte(at: index), quote == .doubleQuote || quote == .singleQuote {
                    let valueStart = index + 1
                    guard let close = bytes[valueStart...].firstIndex(of: quote) else { return nil }
                    value = string(valueStart..<close)
                    index = close + 1
                } else {
                    let valueStart = index
                    while index < bytes.count, !bytes[index].isHTMLSpace, bytes[index] != .greaterThan {
                        index += 1
                    }
                    value = string(valueStart..<index)
                }
            }
            if attributes[attribute] == nil {
                attributes[attribute] = HTMLEntities.decode(value)
            }
        }
    }

    /// After the start tag of an element that holds raw text, as `script` and `style` do: everything up to the
    /// element's own end tag. `decodes` reads character references in it, as `title` and `textarea` do.
    private mutating func readRawText(of name: String, decodes: Bool) {
        let start = position
        var end = bytes.count
        var search = start
        while let candidate = find("</", from: search) {
            let nameEnd = candidate + 2 + name.utf8.count
            if nameEnd <= bytes.count, string(candidate + 2..<nameEnd).lowercased() == name,
               byte(at: nameEnd).map({ $0.isHTMLSpace || $0 == .slash || $0 == .greaterThan }) ?? true {
                end = candidate
                break
            }
            search = candidate + 2
        }
        var text = string(start..<end)
        if decodes {
            text = HTMLEntities.decode(text)
        }
        if dropsLeadingNewline, text.hasPrefix("\n") {
            text.removeFirst()
        }
        dropsLeadingNewline = false
        if !text.isEmpty {
            current.append(HTMLNode(text: text))
        }
        position = end
        if end < bytes.count, let tag = readTag(from: end + 2) {
            position = tag.end
        } else {
            position = bytes.count
        }
        pop(through: name)
    }

    // MARK: Tree

    private mutating func insertText(_ text: String) {
        var text = text
        if dropsLeadingNewline, text.hasPrefix("\n") {
            text.removeFirst()
        }
        dropsLeadingNewline = false
        if !text.isEmpty {
            current.append(HTMLNode(text: text))
        }
    }

    private mutating func startTag(_ tagName: String, attributes: [String: String], selfClosing: Bool) {
        let name = tagName == "image" ? "img" : tagName
        switch name {
        case "html", "head", "body", "frameset", "frame":
            return
        case _ where Self.tableParts.contains(name):
            guard startTablePart(name) else { return }
        case "li":
            closeListItem(named: ["li"])
            closeParagraph()
        case "dd", "dt":
            closeListItem(named: ["dd", "dt"])
            closeParagraph()
        case "h1", "h2", "h3", "h4", "h5", "h6":
            closeParagraph()
            if Self.headings.contains(current.name) {
                stack.removeLast()
            }
        case "a":
            // A link inside a link ends the first one.
            if stack.contains(where: { $0.name == "a" }) {
                pop(through: "a")
            }
        case "option", "optgroup":
            if current.name == "option" {
                stack.removeLast()
            }
            if name == "optgroup", current.name == "optgroup" {
                stack.removeLast()
            }
        case _ where Self.closesParagraph.contains(name):
            closeParagraph()
        default:
            break
        }

        let isForeign = name == "svg" || name == "math" || stack.contains { $0.name == "svg" || $0.name == "math" }
        let staysOpen = !Self.voidElements.contains(name) && !(selfClosing && isForeign)
        // Past a depth, elements go in next to each other rather than inside, as in a browser.
        if staysOpen, stack.count > Self.maximumDepth {
            stack.removeLast()
        }
        let element = HTMLNode(element: name, attributes: attributes)
        current.append(element)
        guard staysOpen else { return }
        stack.append(element)
        if ["pre", "listing", "textarea"].contains(name) {
            dropsLeadingNewline = true
        }
        if Self.rawTextElements.contains(name) || name == "title" || name == "textarea" {
            readRawText(of: name, decodes: name == "title" || name == "textarea")
        } else if name == "plaintext" {
            current.append(HTMLNode(text: string(position..<bytes.count)))
            position = bytes.count
        }
    }

    /// Opens what a table needs around a part of it, as `tbody` around a row. Returns false to ignore the tag, as
    /// browsers do outside a table.
    private mutating func startTablePart(_ name: String) -> Bool {
        guard hasInScope(["table"], scope: Self.tableScope) else { return false }
        switch name {
        case "caption", "colgroup", "tbody", "thead", "tfoot":
            popUntil(["table"])
        case "col":
            popUntil(["table", "colgroup"])
        case "tr":
            popUntil(["tbody", "thead", "tfoot", "table"])
            if current.name == "table" {
                open("tbody")
            }
        default:
            // A cell, which ends the one before it.
            if hasInScope(["td", "th"], scope: Self.tableScope) {
                popUntil(["td", "th"])
                stack.removeLast()
            }
            popUntil(["tr", "tbody", "thead", "tfoot", "table"])
            if current.name == "table" {
                open("tbody")
            }
            if current.name != "tr" {
                open("tr")
            }
        }
        return true
    }

    private mutating func open(_ name: String) {
        let element = HTMLNode(element: name)
        current.append(element)
        stack.append(element)
    }

    private mutating func endTag(_ name: String) {
        switch name {
        case "html", "head", "body", "frameset", "frame":
            return
        case "br":
            startTag("br", attributes: [:], selfClosing: false)
        case "p":
            if !hasInScope(["p"], scope: Self.buttonScope) {
                // A browser makes an empty paragraph for a `</p>` with none open.
                current.append(HTMLNode(element: "p"))
                return
            }
            pop(through: "p")
        case "li":
            if hasInScope(["li"], scope: Self.listItemScope) { pop(through: "li") }
        case "h1", "h2", "h3", "h4", "h5", "h6":
            if hasInScope(Self.headings, scope: Self.defaultScope) {
                popUntil(Self.headings)
                stack.removeLast()
            }
        case _ where Self.tableParts.contains(name) || name == "table":
            if hasInScope([name], scope: Self.tableScope) { pop(through: name) }
        case _ where Self.special.contains(name):
            if hasInScope([name], scope: Self.defaultScope) { pop(through: name) }
        default:
            // Any other end tag closes its element, unless a block that holds the element is still open inside it.
            for element in stack.reversed() {
                if element.name == name {
                    pop(through: name)
                    return
                }
                if Self.special.contains(element.name) { return }
            }
        }
    }

    /// Ends the open `li`, or `dd` or `dt`, that a new one follows.
    private mutating func closeListItem(named names: Set<String>) {
        for element in stack.reversed() {
            if names.contains(element.name) {
                pop(through: element.name)
                return
            }
            if Self.special.contains(element.name), !["address", "div", "p"].contains(element.name) { return }
        }
    }

    private mutating func closeParagraph() {
        if hasInScope(["p"], scope: Self.buttonScope) {
            pop(through: "p")
        }
    }

    private func hasInScope(_ names: Set<String>, scope: Set<String>) -> Bool {
        for element in stack.reversed() {
            if names.contains(element.name) { return true }
            if scope.contains(element.name) { return false }
        }
        return false
    }

    /// Closes elements until the innermost one named `name` is closed too, if one is open.
    private mutating func pop(through name: String) {
        guard let index = stack.lastIndex(where: { $0.name == name }), index > 0 else { return }
        stack.removeSubrange(index...)
    }

    /// Closes elements until the current one has one of `names`, or only the root is left.
    private mutating func popUntil(_ names: Set<String>) {
        while stack.count > 1, !names.contains(current.name) {
            stack.removeLast()
        }
    }

    // MARK: Bytes

    private func byte(at index: Int) -> UInt8? {
        index < bytes.count ? bytes[index] : nil
    }

    private func string(_ range: Range<Int>) -> String {
        String(decoding: bytes[range], as: UTF8.self)
    }

    private func starts(with prefix: String, at index: Int) -> Bool {
        let prefix = Array(prefix.utf8)
        return index + prefix.count <= bytes.count && bytes[index..<index + prefix.count].elementsEqual(prefix)
    }

    private func find(_ needle: String, from start: Int) -> Int? {
        let needle = Array(needle.utf8)
        var index = start
        while index + needle.count <= bytes.count {
            if bytes[index] == needle[0], bytes[index..<index + needle.count].elementsEqual(needle) {
                return index
            }
            index += 1
        }
        return nil
    }

    private mutating func skipPastGreaterThan(from start: Int) {
        position = bytes[min(start, bytes.count)...].firstIndex(of: .greaterThan).map { $0 + 1 } ?? bytes.count
    }

    // MARK: Elements

    /// Browsers stop nesting at 512. This stops at half that, so converting the tree, which recurses once per level,
    /// fits in the stack of a thread other than the main one.
    private static let maximumDepth = 256
    static let voidElements: Set<String> = [
        "area", "base", "basefont", "bgsound", "br", "col", "embed", "frame", "hr", "img", "input", "keygen", "link",
        "meta", "param", "source", "track", "wbr",
    ]
    /// Elements whose content is text up to their end tag. Reading `noscript` this way is harmless, since its content
    /// is dropped.
    private static let rawTextElements: Set<String> = ["script", "style", "xmp", "iframe", "noembed", "noframes", "noscript"]
    private static let headings: Set<String> = ["h1", "h2", "h3", "h4", "h5", "h6"]
    private static let tableParts: Set<String> = ["caption", "colgroup", "col", "tbody", "thead", "tfoot", "tr", "td", "th"]
    /// Start tags that end an open paragraph. A table doesn't, as in a page without a doctype.
    private static let closesParagraph: Set<String> = [
        "address", "article", "aside", "blockquote", "center", "details", "dialog", "dir", "div", "dl", "fieldset",
        "figcaption", "figure", "footer", "header", "hgroup", "main", "menu", "nav", "ol", "p", "search", "section",
        "summary", "ul", "pre", "listing", "form", "plaintext", "xmp", "hr",
    ]
    private static let defaultScope: Set<String> = [
        "#root", "applet", "caption", "html", "table", "td", "th", "marquee", "object", "template",
    ]
    private static let listItemScope = defaultScope.union(["ol", "ul"])
    private static let buttonScope = defaultScope.union(["button"])
    private static let tableScope: Set<String> = ["#root", "html", "table", "template"]
    /// Elements an end tag can't close past, so a stray `</b>` inside a `div` leaves the `div` open.
    private static let special: Set<String> = [
        "#root", "address", "applet", "area", "article", "aside", "base", "basefont", "bgsound", "blockquote", "body",
        "br", "button", "caption", "center", "col", "colgroup", "dd", "details", "dir", "div", "dl", "dt", "embed",
        "fieldset", "figcaption", "figure", "footer", "form", "frame", "frameset", "h1", "h2", "h3", "h4", "h5", "h6",
        "head", "header", "hgroup", "hr", "html", "iframe", "img", "input", "keygen", "li", "link", "listing", "main",
        "marquee", "menu", "meta", "nav", "noembed", "noframes", "noscript", "object", "ol", "p", "param", "plaintext",
        "pre", "script", "search", "section", "select", "source", "style", "summary", "table", "tbody", "td",
        "template", "textarea", "tfoot", "th", "thead", "title", "tr", "track", "ul", "wbr", "xmp",
    ]
}

private extension UInt8 {
    static let newline = UInt8(ascii: "\n")
    static let carriageReturn = UInt8(ascii: "\r")
    static let lessThan = UInt8(ascii: "<")
    static let greaterThan = UInt8(ascii: ">")
    static let slash = UInt8(ascii: "/")
    static let exclamation = UInt8(ascii: "!")
    static let question = UInt8(ascii: "?")
    static let equals = UInt8(ascii: "=")
    static let doubleQuote = UInt8(ascii: "\"")
    static let singleQuote = UInt8(ascii: "'")

    var isASCIILetter: Bool { (0x41...0x5A).contains(self) || (0x61...0x7A).contains(self) }
    /// Tab, line feed, form feed, carriage return and space.
    var isHTMLSpace: Bool { self == 0x20 || self == 0x09 || self == 0x0A || self == 0x0C || self == 0x0D }
}
