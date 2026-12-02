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

    @Test func leavesOutACenterTooFarOutToPlace() throws {
        let card = #"{"nodes":[{"id":"n","type":"text","text":"N","x":12,"y":-30,"width":250,"height":60}],"edges":[]"#
        for center in [#"{"x":1e19,"y":0}"#, #"{"x":0,"y":-9.2e18}"#, #"{"x":1e15,"y":0}"#, #"{"x":5e15,"y":5e15}"#] {
            let clipboard = try #require(CanvasClipboard(parsing: card + #","center":"# + center + "}"))
            #expect(clipboard.center == nil)
            var canvas = CanvasFile()
            canvas.paste(clipboard, centeredAt: CGPoint(x: 400, y: 400))
            #expect(canvas.nodes.map { [$0.x, $0.y] } == [[12, -30]])
        }
        let nearTheEdge = try #require(CanvasClipboard(parsing: card + #","center":{"x":-999999999999999,"y":0.5}}"#))
        #expect(nearTheEdge.center == CGPoint(x: -999_999_999_999_999, y: 0.5))
    }

    @Test func pastesNothingWhenTheMoveIsTooFarToCount() {
        let node = CanvasNode(id: "n", content: .text("N"), x: 0, y: 0, width: 250, height: 60)
        var canvas = CanvasFile()
        let added = canvas.paste(CanvasClipboard(nodes: [node], edges: [], center: CGPoint(x: 1e19, y: 0)), centeredAt: .zero)
        #expect(added.isEmpty)
        #expect(canvas.nodes.isEmpty)
    }

    @Test func leavesOutCardsTheMoveTakesOffTheBoard() throws {
        let cards = [
            CanvasNode(id: "a", content: .text("A"), x: 0, y: 0, width: 250, height: 60),
            CanvasNode(id: "b", content: .text("B"), x: 1, y: 0, width: 250, height: 60),
            CanvasNode(id: "c", content: .text("C"), x: -2, y: 0, width: 250, height: 60),
        ]
        let edges = [
            CanvasEdge(id: "ab", from: .init(node: "a", shape: .none), to: .init(node: "b", shape: .arrow)),
            CanvasEdge(id: "ca", from: .init(node: "c", shape: .none), to: .init(node: "a", shape: .arrow)),
        ]
        // Moved 999,999,999,999,999 to the right: `a` lands on the last coordinate that reads, `b` one past it.
        var canvas = CanvasFile()
        let added = canvas.paste(CanvasClipboard(nodes: cards, edges: edges, center: CGPoint(x: -999_999_999_999_999, y: 0)), centeredAt: .zero)
        #expect(added.count == 2)
        #expect(canvas.nodes.map(\.content) == [.text("A"), .text("C")])
        #expect(canvas.nodes.map(\.x) == [999_999_999_999_999, 999_999_999_999_997])
        #expect(canvas.edges.count == 1)
        #expect(canvas.edges.first?.from.node == added[1] && canvas.edges.first?.to.node == added[0])

        // What the paste writes reads back as the same board.
        let reread = try CanvasFile(parsing: canvas.text)
        #expect(reread.problems.isEmpty)
        #expect(reread.nodes.map(\.x) == canvas.nodes.map(\.x))
    }

    @Test func leavesOutCardsTheMoveWouldOverflow() {
        let node = CanvasNode(id: "n", content: .text("N"), x: 900_000_000_000_000, y: 0, width: 250, height: 60)
        var canvas = CanvasFile()
        // A move just short of Int.max, which a card already far to the right can't take.
        let added = canvas.paste(CanvasClipboard(nodes: [node], edges: [], center: CGPoint(x: -9.2233720368547e18, y: 0)), centeredAt: .zero)
        #expect(added.isEmpty)
        #expect(canvas.nodes.isEmpty)
    }

    @Test func pastesInTheOrderObsidiansCanvasChecks() {
        #expect(CanvasClipboard.paste(hasFileURLs: true, hasPicture: true, hasCards: true, hasText: true) == .files)
        // A picture wins over the address a browser's Copy Image leaves, or the text of copied spreadsheet cells.
        #expect(CanvasClipboard.paste(hasFileURLs: false, hasPicture: true, hasCards: false, hasText: true) == .picture)
        #expect(CanvasClipboard.paste(hasFileURLs: false, hasPicture: true, hasCards: true, hasText: false) == .picture)
        #expect(CanvasClipboard.paste(hasFileURLs: false, hasPicture: false, hasCards: true, hasText: true) == .cards)
        #expect(CanvasClipboard.paste(hasFileURLs: false, hasPicture: false, hasCards: false, hasText: true) == .text)
        #expect(CanvasClipboard.paste(hasFileURLs: false, hasPicture: false, hasCards: false, hasText: false) == nil)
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
