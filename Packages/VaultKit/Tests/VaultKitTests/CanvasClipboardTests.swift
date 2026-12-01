import CoreGraphics
import Foundation
import Testing
@testable import VaultKit

/// A group holding two connected cards, a card outside it, and an edge from inside the group to it.
private let board = tabbed(#"""
    {
        "nodes":[
            {"id":"g","type":"group","x":0,"y":0,"width":600,"height":400,"label":"Fase 1"},
            {"id":"a","type":"text","text":"A","shape":"pill","x":40,"y":40,"width":200,"height":100},
            {"id":"b","type":"file","file":"Notas/B.md","x":300,"y":200,"width":250,"height":150,"color":"2"},
            {"id":"c","type":"link","url":"https://obsidian.md","x":800,"y":40,"width":300,"height":200}
        ],
        "edges":[
            {"id":"ab","fromNode":"a","fromSide":"right","toNode":"b","toSide":"left","weight":2},
            {"id":"bc","fromNode":"b","fromSide":"right","toNode":"c","toSide":"left","label":"fonte"}
        ]
    }
    """#)

@Suite struct CanvasClipboardTests {
    @Test func copiesTheSelectedNodesWithTheEdgesBetweenThemAsObsidianDoes() throws {
        let canvas = try CanvasFile(parsing: board)
        let clipboard = try #require(CanvasClipboard(copying: ["b", "a"], from: canvas))
        #expect(clipboard.nodes.map(\.id) == ["a", "b"])
        #expect(clipboard.edges.map(\.id) == ["ab"])
        // The middle of the box around both cards: x from 40 to 550, y from 40 to 350.
        #expect(clipboard.center == CGPoint(x: 295, y: 195))
        #expect(clipboard.text == #"{"nodes":[{"id":"a","type":"text","text":"A","shape":"pill","x":40,"y":40,"width":200,"height":100},{"id":"b","type":"file","file":"Notas/B.md","x":300,"y":200,"width":250,"height":150,"color":"2"}],"edges":[{"id":"ab","fromNode":"a","fromSide":"right","toNode":"b","toSide":"left","weight":2}],"center":{"x":295,"y":195}}"#)
    }

    @Test func copiesAGroupWithoutTheCardsInsideIt() throws {
        let canvas = try CanvasFile(parsing: board)
        let clipboard = try #require(CanvasClipboard(copying: ["g"], from: canvas))
        #expect(clipboard.nodes.map(\.id) == ["g"])
        #expect(clipboard.edges.isEmpty)
        #expect(clipboard.text.hasSuffix(#""center":{"x":300,"y":200}}"#))
    }

    @Test func copiesNothingWithoutANode() throws {
        let canvas = try CanvasFile(parsing: board)
        #expect(CanvasClipboard(copying: [], from: canvas) == nil)
        #expect(CanvasClipboard(copying: ["ab"], from: canvas) == nil)
    }

    @Test func writesAHalfUnitCenterAsJavaScriptDoes() throws {
        let canvas = try CanvasFile(parsing: board)
        let clipboard = try #require(CanvasClipboard(copying: ["a"], from: canvas))
        let moved = CanvasClipboard(nodes: clipboard.nodes, edges: [], center: CGPoint(x: 140.5, y: -90))
        #expect(moved.text.hasSuffix(#""center":{"x":140.5,"y":-90}}"#))
    }

    @Test func pastesWithNewIdsCenteredOnThePoint() throws {
        let source = try CanvasFile(parsing: board)
        let copied = try #require(CanvasClipboard(copying: ["a", "b", "c"], from: source))
        let clipboard = try #require(CanvasClipboard(parsing: copied.text))
        var canvas = try CanvasFile(parsing: board)
        let added = canvas.paste(clipboard, centeredAt: CGPoint(x: 1000, y: 1000))

        #expect(added.count == 3)
        #expect(Set(added).isDisjoint(with: ["g", "a", "b", "c"]))
        #expect(added.allSatisfy { $0.count == 16 && $0.allSatisfy(\.isHexDigit) })
        #expect(canvas.nodes.map(\.id) == ["g", "a", "b", "c"] + added)
        // Copied from x 40 to 1100 and y 40 to 350, so the middle was (570, 195).
        let pasted = canvas.nodes.suffix(3).map { [$0.x, $0.y, $0.width, $0.height] }
        #expect(pasted == [[470, 845, 200, 100], [730, 1005, 250, 150], [1230, 845, 300, 200]])

        // Both edges came along, joined to the copies, with their own new ids.
        #expect(canvas.edges.count == 4)
        let (ab, bc) = (canvas.edges[2], canvas.edges[3])
        #expect(ab.from.node == added[0] && ab.to.node == added[1])
        #expect(bc.from.node == added[1] && bc.to.node == added[2] && bc.label == "fonte")
        #expect(!["ab", "bc"].contains(ab.id) && ab.id != bc.id)

        // Keys the app doesn't know, and the key order, stay as copied.
        let text = canvas.text
        #expect(text.contains(#"{"id":"\#(added[0])","type":"text","text":"A","shape":"pill","x":470,"y":845,"width":200,"height":100}"#))
        #expect(text.contains(#"{"id":"\#(ab.id)","fromNode":"\#(added[0])","fromSide":"right","toNode":"\#(added[1])","toSide":"left","weight":2}"#))
    }

    @Test func leavesOutEdgesWhoseNodesDidNotComeAlong() throws {
        let clipboard = try #require(CanvasClipboard(parsing: #"""
            {"nodes":[{"id":"x","type":"text","text":"X","x":0,"y":0,"width":100,"height":50}],
             "edges":[{"id":"xy","fromNode":"x","toNode":"y"},{"id":"xx","fromNode":"x","toNode":"x"}]}
            """#))
        var canvas = CanvasFile()
        let added = canvas.paste(clipboard, centeredAt: CGPoint(x: 500, y: 500))
        #expect(canvas.edges.count == 1)
        #expect(canvas.edges[0].from.node == added[0] && canvas.edges[0].to.node == added[0])
    }

    @Test func pastesWithoutACenterWhereTheCardsWere() throws {
        let clipboard = try #require(CanvasClipboard(parsing: #"{"nodes":[{"type":"text","text":"Sem id","x":12,"y":-30,"width":250,"height":60}],"edges":[]}"#))
        var canvas = CanvasFile()
        let added = canvas.paste(clipboard, centeredAt: CGPoint(x: 900, y: 900))
        #expect(added.count == 1)
        #expect(added[0].count == 16)
        #expect(canvas.nodes.map { [$0.x, $0.y] } == [[12, -30]])
        #expect(canvas.nodes[0].content == .text("Sem id"))
    }

    @Test func pastesNothingWithoutBothLists() {
        #expect(CanvasClipboard(parsing: "") == nil)
        #expect(CanvasClipboard(parsing: "not json") == nil)
        #expect(CanvasClipboard(parsing: #"{"nodes":[]}"#) == nil)
        #expect(CanvasClipboard(parsing: #"{"edges":[]}"#) == nil)
        #expect(CanvasClipboard(parsing: #"{"nodes":{},"edges":[]}"#) == nil)
        #expect(CanvasClipboard(parsing: #"[]"#) == nil)
    }

    @Test func readsWhatObsidianCopies() throws {
        // Shaped as Obsidian 1.15's `handleCopy` writes it: a text card and a web page card joined by an edge.
        let copied = #"{"nodes":[{"id":"6c1d2a7e9b0f3c48","type":"text","text":"Olá","x":-125,"y":-30,"width":250,"height":60},{"id":"0aa1b2c3d4e5f607","type":"link","url":"https://obsidian.md","x":200,"y":-30,"width":400,"height":400,"color":"4"}],"edges":[{"id":"9f8e7d6c5b4a3921","fromNode":"6c1d2a7e9b0f3c48","fromSide":"right","toNode":"0aa1b2c3d4e5f607","toSide":"left"}],"center":{"x":237.5,"y":170}}"#
        let clipboard = try #require(CanvasClipboard(parsing: copied))
        #expect(clipboard.center == CGPoint(x: 237.5, y: 170))
        #expect(clipboard.nodes.map(\.content) == [.text("Olá"), .link("https://obsidian.md")])
        #expect(clipboard.edges.count == 1)

        var canvas = CanvasFile()
        canvas.paste(clipboard, centeredAt: CGPoint(x: 0, y: 0))
        // The move rounds half up, as the app reads a coordinate of -362.5: -237.5 becomes -237 for every card.
        #expect(canvas.nodes.map { [$0.x, $0.y] } == [[-362, -200], [-37, -200]])
    }
}

@Suite struct ChromiumCustomDataTests {
    @Test func writesTheTypeAndDataAsAChromiumPickle() {
        let data = ChromiumCustomData.encode([(type: "obsidian/canvas", data: "{}")])
        var expected: [UInt8] = [48, 0, 0, 0] // the payload's size
        expected += [1, 0, 0, 0] // one pair
        expected += [15, 0, 0, 0] + "obsidian/canvas".utf8.flatMap { [$0, 0] } + [0, 0] // padded to four bytes
        expected += [2, 0, 0, 0] + [0x7B, 0, 0x7D, 0]
        #expect([UInt8](data) == expected)
    }

    @Test func readsBackWhatItWrites() {
        let json = #"{"nodes":[{"text":"Olá 🧭"}],"edges":[]}"#
        let data = ChromiumCustomData.encode([(type: "text/x-other", data: "abc"), (type: "obsidian/canvas", data: json)])
        #expect(ChromiumCustomData.decode(data) == ["text/x-other": "abc", "obsidian/canvas": json])
        #expect(ChromiumCustomData.decode(ChromiumCustomData.encode([])) == [:])
    }

    @Test func keepsTheFirstOfATypeThatComesTwice() {
        let data = ChromiumCustomData.encode([(type: "a", data: "1"), (type: "a", data: "2")])
        #expect(ChromiumCustomData.decode(data) == ["a": "1"])
    }

    @Test func refusesWhatChromiumWouldNotRead() {
        let good = [UInt8](ChromiumCustomData.encode([(type: "obsidian/canvas", data: "{}")]))
        // Too short for a header, a payload larger than the data, and a header that doesn't end on four bytes.
        #expect(ChromiumCustomData.decode(Data([1, 0])) == nil)
        #expect(ChromiumCustomData.decode(Data([255, 0, 0, 0] + good.dropFirst(4))) == nil)
        #expect(ChromiumCustomData.decode(Data(good + [0])) == nil)
        // A pair cut short, and a negative length.
        #expect(ChromiumCustomData.decode(Data([44, 0, 0, 0] + good.dropFirst(4).dropLast(4))) == nil)
        #expect(ChromiumCustomData.decode(Data([8, 0, 0, 0, 1, 0, 0, 0, 255, 255, 255, 255])) == nil)
    }
}
