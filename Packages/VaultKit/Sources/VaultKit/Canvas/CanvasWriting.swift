import Foundation

extension CanvasFile {
    /// The file as Obsidian writes it: tab indentation, one line per node and edge, no newline at the end.
    ///
    /// Keys keep the order they were read in. Obsidian's own save moves `x`, `y`, `width`, `height` and
    /// `color` after the other keys, so a file it wrote already has that order. A file from another app
    /// keeps its own order. A value that still reads the same keeps its spelling, so an unchanged canvas
    /// from Obsidian comes back byte for byte.
    public var text: String {
        var json = self.json
        // A new file gets both lists, as Obsidian writes them.
        let isNew = json["nodes"] == nil && json["edges"] == nil
        if isNew || json["nodes"] != nil || !nodes.isEmpty {
            json["nodes"] = .array(nodes.map { .object($0.mergedJSON) })
        }
        if isNew || json["edges"] != nil || !edges.isEmpty {
            json["edges"] = .array(edges.map { .object($0.mergedJSON) })
        }
        return OrderedJSON.object(json).obsidianText
    }
}

extension CanvasNode {
    /// The keys only one type of node has, removed when a node changes type.
    private static let keysByType = [
        "text": ["text"],
        "file": ["file", "subpath"],
        "link": ["url"],
        "group": ["label", "background", "backgroundStyle"],
    ]

    /// The JSON the node was read from with the model's values written in. A new node's keys come in
    /// the order Obsidian writes: `id`, `type`, the content, the frame, `color`, then a group's label and
    /// background.
    var mergedJSON: JSONObject {
        var json = self.json
        // A node read from a file has at least its id. A new one writes the values that a missing key
        // would read as, like an empty text or an `x` of 0.
        let isNew = json.isEmpty
        json.write("id", .string(id), unless: CanvasValue.string(json["id"]) == id)

        let typeAsRead = CanvasValue.string(json["type"]) ?? ""
        let isNewContent = isNew || typeAsRead != type
        if typeAsRead != type {
            for key in Self.keysByType[typeAsRead] ?? [] {
                json[key] = nil
            }
            json["type"] = .string(type)
        }

        switch content {
        case .text(let text):
            json.write("text", .string(text), unless: !isNewContent && CanvasValue.string(json["text"]) ?? "" == text)
        case .file(let file, let subpath):
            json.write("file", .string(file), unless: !isNewContent && CanvasValue.string(json["file"]) ?? "" == file)
            json.write("subpath", subpath.map(OrderedJSON.string), unless: CanvasValue.string(json["subpath"]) == subpath)
        case .link(let url):
            json.write("url", .string(url), unless: !isNewContent && CanvasValue.string(json["url"]) ?? "" == url)
        case .group, .unknown:
            break
        }

        json.write("x", .int(x), unless: !isNew && CanvasValue.coordinate(json["x"]) ?? 0 == x)
        json.write("y", .int(y), unless: !isNew && CanvasValue.coordinate(json["y"]) ?? 0 == y)
        json.write("width", .int(width), unless: !isNew && CanvasValue.coordinate(json["width"]) ?? Self.defaultSize == width)
        json.write("height", .int(height), unless: !isNew && CanvasValue.coordinate(json["height"]) ?? Self.defaultSize == height)
        json.write("color", color.map { .string($0.rawValue) }, unless: CanvasValue.color(json["color"]) == color)

        if case .group(let label, let background, let style) = content {
            json.write("label", label.map(OrderedJSON.string), unless: CanvasValue.string(json["label"]) == label)
            json.write("background", background.map(OrderedJSON.string), unless: CanvasValue.string(json["background"]) == background)
            json.write(
                "backgroundStyle", style.map { .string($0.rawValue) },
                unless: CanvasValue.backgroundStyle(json["backgroundStyle"]) == style
            )
        }
        return json
    }
}

extension CanvasEdge {
    /// A new edge's keys come in the order Obsidian writes them. The ends' default shapes are left out.
    var mergedJSON: JSONObject {
        var json = self.json
        json.write("id", .string(id), unless: CanvasValue.string(json["id"]) == id)
        json.write("fromNode", .string(from.node), unless: CanvasValue.string(json["fromNode"]) == from.node)
        json.write("fromSide", from.side.map { .string($0.rawValue) }, unless: CanvasValue.side(json["fromSide"]) == from.side)
        json.write("toNode", .string(to.node), unless: CanvasValue.string(json["toNode"]) == to.node)
        json.write("toSide", to.side.map { .string($0.rawValue) }, unless: CanvasValue.side(json["toSide"]) == to.side)
        json.write(
            "fromEnd", from.shape == .none ? nil : .string(from.shape.rawValue),
            unless: CanvasValue.endShape(json["fromEnd"]) ?? CanvasEndShape.none == from.shape
        )
        json.write(
            "toEnd", to.shape == .arrow ? nil : .string(to.shape.rawValue),
            unless: CanvasValue.endShape(json["toEnd"]) ?? CanvasEndShape.arrow == to.shape
        )
        json.write("color", color.map { .string($0.rawValue) }, unless: CanvasValue.color(json["color"]) == color)
        json.write("label", label.map(OrderedJSON.string), unless: CanvasValue.string(json["label"]).flatMap(CanvasValue.label) == label)
        return json
    }
}

private extension JSONObject {
    /// Leaves the key alone when the file's value already reads as the model's: `10.0` stays for `10`,
    /// and a value the app couldn't read stays while the model doesn't change it. `nil` removes the key.
    mutating func write(_ key: String, _ value: OrderedJSON?, unless unchanged: Bool) {
        if !unchanged {
            self[key] = value
        }
    }
}
