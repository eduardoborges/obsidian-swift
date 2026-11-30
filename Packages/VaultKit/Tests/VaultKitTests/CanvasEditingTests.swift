import CoreGraphics
import Foundation
import Testing
@testable import VaultKit

private extension CanvasNode {
    var box: [Int] { [x, y, width, height] }
}

/// The same numbers each run, so ids made from it can be written into the expected text.
private struct CountingGenerator: RandomNumberGenerator {
    var value: UInt64 = 0

    mutating func next() -> UInt64 {
        value += 1
        return value
    }
}

/// A board with a group holding two cards, a card outside it, and edges between them.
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

@Suite struct CanvasEditingTests {
    @Test func makesIdsOfSixteenHexDigitsThatNoNodeOrEdgeHas() throws {
        let canvas = try CanvasFile(parsing: board)
        var generator = CountingGenerator()
        let first = canvas.newID(using: &generator)
        #expect(first == "0000000000000001")

        let random = canvas.newID()
        #expect(random.count == 16)
        #expect(random.allSatisfy { $0.isHexDigit && !$0.isUppercase })

        var taken = CanvasFile(nodes: [CanvasNode(id: "0000000000000001", content: .text(""), x: 0, y: 0, width: 1, height: 1)])
        generator = CountingGenerator()
        let second = taken.newID(using: &generator)
        #expect(second == "0000000000000002")
        taken.edges.append(CanvasEdge(id: "0000000000000002", from: .init(node: "x", shape: .none), to: .init(node: "y", shape: .arrow)))
        generator = CountingGenerator()
        let third = taken.newID(using: &generator)
        #expect(third == "0000000000000003")
    }

    @Test func writesANewCardAndConnectionAsObsidianDoes() throws {
        var canvas = try CanvasFile(parsing: board)
        let card = canvas.addNode(.text(""), frame: CGRect(x: 900.4, y: 400, width: 250, height: 60))
        let edge = canvas.connect(from: "c", side: .bottom, to: card.id, side: .top)
        #expect(card.box == [900, 400, 250, 60])
        #expect(canvas.text == board
            .replacingOccurrences(
                of: #""width":300,"height":200}"#,
                with: #""width":300,"height":200},"# + "\n\t\t" + #"{"id":"\#(card.id)","type":"text","text":"","x":900,"y":400,"width":250,"height":60}"#
            )
            .replacingOccurrences(
                of: #""label":"fonte"}"#,
                with: #""label":"fonte"},"# + "\n\t\t" + #"{"id":"\#(edge.id)","fromNode":"c","fromSide":"bottom","toNode":"\#(card.id)","toSide":"top"}"#
            ))
    }

    @Test func connectsTwoNodesByTheSidesThatFaceEachOther() throws {
        var canvas = try CanvasFile(parsing: board)
        let maybeAcross = canvas.connect(from: "a", to: "c")
        let across = try #require(maybeAcross)
        #expect((across.from.side, across.to.side) == (.right, .left))
        #expect((across.from.shape, across.to.shape) == (.none, .arrow))
        let maybeDown = canvas.connect(from: "a", to: "b")
        let down = try #require(maybeDown)
        #expect((down.from.side, down.to.side) == (.bottom, .top))
        #expect(canvas.connect(from: "a", to: "missing") == nil)
        #expect(canvas.text.contains(#"{"id":"\#(across.id)","fromNode":"a","fromSide":"right","toNode":"c","toSide":"left"}"#))
        #expect(canvas.edges(of: "a").map(\.id) == ["ab", across.id, down.id])
        #expect(canvas.edges(of: "c").map(\.id) == ["bc", across.id])
    }

    @Test func resizesFromTheKeyboardDownToTheMinimum() throws {
        var canvas = try CanvasFile(parsing: board)
        canvas.resizeNodes(["a", "c"], width: 10, height: -20)
        #expect(canvas.node(withID: "a")?.box == [40, 40, 210, 80])
        #expect(canvas.node(withID: "c")?.box == [800, 40, 310, 180])
        canvas.resizeNodes(["a"], width: -1000, height: -1000)
        #expect(canvas.node(withID: "a")?.box == [40, 40, 50, 30])
        #expect(canvas.text.contains(#""shape":"pill","x":40,"y":40,"width":50,"height":30}"#))
    }

    @Test func editsOnlyTheNodeDrawnForADuplicateID() {
        var canvas = CanvasFile(nodes: [
            CanvasNode(id: "x", content: .text("shown"), x: 0, y: 0, width: 100, height: 50),
            CanvasNode(id: "x", content: .text("hidden"), x: 0, y: 200, width: 100, height: 50),
            CanvasNode(id: "y", content: .text("other"), x: 300, y: 0, width: 100, height: 50),
        ])
        canvas.setContent(.text("typed"), ofNode: "x")
        canvas.setFrame(CGRect(x: 10, y: 10, width: 120, height: 60), ofNode: "x")
        canvas.moveNodes(["x"], x: 5, y: 0)
        canvas.resizeNodes(["x"], width: 10, height: 0)
        canvas.setColor(.preset(.red), of: ["x"])
        #expect(canvas.nodes.map(\.content) == [.text("typed"), .text("hidden"), .text("other")])
        #expect(canvas.nodes.map(\.box) == [[15, 10, 130, 60], [0, 200, 100, 50], [300, 0, 100, 50]])
        #expect(canvas.nodes.map(\.color) == [.preset(.red), nil, nil])

        canvas.remove(nodes: ["x"])
        #expect(canvas.nodes.map(\.content) == [.text("hidden"), .text("other")])
    }

    @Test func movesAGroupWithTheCardsInsideIt() throws {
        var canvas = try CanvasFile(parsing: board)
        let moving = canvas.nodesMoving(with: ["g"])
        #expect(moving == ["g", "a", "b"])
        #expect(canvas.nodesMoving(with: ["a"]) == ["a"])

        canvas.moveNodes(moving, x: 20, y: -40)
        #expect(canvas.nodes.map(\.box) == [[20, -40, 600, 400], [60, 0, 200, 100], [320, 160, 250, 150], [800, 40, 300, 200]])
        // Only the coordinates change: unknown keys and the rest of the line stay as written.
        var expected = board
        for (old, new) in [
            (#""x":0,"y":0,"width":600"#, #""x":20,"y":-40,"width":600"#),
            (#""x":40,"y":40,"width":200"#, #""x":60,"y":0,"width":200"#),
            (#""x":300,"y":200,"width":250"#, #""x":320,"y":160,"width":250"#),
        ] {
            expected = expected.replacingOccurrences(of: old, with: new)
        }
        #expect(canvas.text == expected)
    }

    @Test func tellsWhatAGroupHoldsByPosition() throws {
        var canvas = try CanvasFile(parsing: board)
        // `a` sticks out of the group once it's moved, so it no longer moves with it.
        canvas.moveNodes(["a"], x: 500, y: 0)
        #expect(canvas.nodesMoving(with: ["g"]) == ["g", "b"])
        #expect(canvas.group(containing: canvas.node(withID: "b")!)?.id == "g")
        #expect(canvas.group(containing: canvas.node(withID: "a")!) == nil)
    }

    @Test func resizesACardThroughItsFrame() throws {
        var canvas = try CanvasFile(parsing: board)
        canvas.setFrame(CGRect(x: 40, y: 40, width: 320.6, height: 99.5), ofNode: "a")
        #expect(canvas.node(withID: "a")?.box == [40, 40, 321, 100])
        #expect(canvas.text.contains(#""shape":"pill","x":40,"y":40,"width":321,"height":100}"#))
    }

    @Test func removesNodesWithTheirEdges() throws {
        var canvas = try CanvasFile(parsing: board)
        canvas.remove(nodes: ["b"])
        #expect(canvas.nodes.map(\.id) == ["g", "a", "c"])
        #expect(canvas.edges.isEmpty)
        #expect(canvas.text == tabbed(#"""
            {
                "nodes":[
                    {"id":"g","type":"group","x":0,"y":0,"width":600,"height":400,"label":"Fase 1"},
                    {"id":"a","type":"text","text":"A","shape":"pill","x":40,"y":40,"width":200,"height":100},
                    {"id":"c","type":"link","url":"https://obsidian.md","x":800,"y":40,"width":300,"height":200}
                ],
                "edges":[]
            }
            """#))

        var edgeOnly = try CanvasFile(parsing: board)
        edgeOnly.remove(nodes: [], edges: ["bc"])
        #expect(edgeOnly.nodes.count == 4)
        #expect(edgeOnly.edges.map(\.id) == ["ab"])
    }

    @Test func duplicatesCardsWithTheEdgesBetweenThemAndTheirUnknownKeys() throws {
        var canvas = try CanvasFile(parsing: board)
        let copies = canvas.duplicate(["a", "b"], offsetX: 30, offsetY: 30)
        #expect(copies.count == 2)
        let (a2, b2) = (copies["a"]!, copies["b"]!)
        #expect(canvas.nodes.map(\.id) == ["g", "a", "b", "c", a2, b2])
        #expect(canvas.node(withID: a2)?.box == [70, 70, 200, 100])
        #expect(canvas.edges.count == 3)
        let edge = canvas.edges[2]
        #expect(edge.from.node == a2 && edge.to.node == b2)

        let text = canvas.text
        #expect(text.contains(#"{"id":"\#(a2)","type":"text","text":"A","shape":"pill","x":70,"y":70,"width":200,"height":100}"#))
        #expect(text.contains(#"{"id":"\#(b2)","type":"file","file":"Notas/B.md","x":330,"y":230,"width":250,"height":150,"color":"2"}"#))
        #expect(text.contains(#"{"id":"\#(edge.id)","fromNode":"\#(a2)","fromSide":"right","toNode":"\#(b2)","toSide":"left","weight":2}"#))
        // The edge to `c`, whose card wasn't copied, isn't either.
        #expect(!canvas.edges.contains { $0.from.node == b2 && $0.to.node == "c" })
    }

    @Test func groupsTheSelectionUnderItsCards() throws {
        var canvas = try CanvasFile(parsing: board)
        let added = canvas.group(["b", "c"], label: "Novo")
        let group = try #require(added)
        #expect(group.box == [280, 20, 840, 350])
        #expect(canvas.nodes.map(\.id) == ["g", "a", group.id, "b", "c"])
        #expect(canvas.text.contains(#"{"id":"\#(group.id)","type":"group","x":280,"y":20,"width":840,"height":350,"label":"Novo"}"#))
        #expect(canvas.nodesMoving(with: [group.id]) == [group.id, "b", "c"])
        let none = canvas.group([])
        #expect(none == nil)
    }

    @Test func connectsToANewCardDroppedOnEmptyCanvas() throws {
        var canvas = try CanvasFile(parsing: board)
        let right = canvas.connectToNewCard(from: "c", side: .right, at: CGPoint(x: 1300, y: 140))
        let toTheRight = try #require(right)
        #expect(toTheRight.node.box == [1300, 110, 250, 60])
        #expect(toTheRight.edge.to == CanvasEdge.End(node: toTheRight.node.id, side: .left, shape: .arrow))
        #expect(toTheRight.edge.from == CanvasEdge.End(node: "c", side: .right, shape: .none))

        let bottom = canvas.connectToNewCard(from: "c", side: .bottom, at: CGPoint(x: 950, y: 500))
        let below = try #require(bottom)
        #expect(below.node.box == [825, 500, 250, 60])
        #expect(below.edge.to.side == .top)

        let top = canvas.connectToNewCard(from: "c", side: .top, at: CGPoint(x: 950, y: -200))
        let above = try #require(top)
        #expect(above.node.box == [825, -260, 250, 60])
        #expect(above.edge.to.side == .bottom)
        let missing = canvas.connectToNewCard(from: "missing", side: .top, at: .zero)
        #expect(missing == nil)
    }

    @Test func colorsNodesAndEdges() throws {
        var canvas = try CanvasFile(parsing: board)
        canvas.setColor(.preset(.purple), of: ["a", "bc"])
        canvas.setColor(nil, of: ["b"])
        #expect(canvas.node(withID: "a")?.color == .preset(.purple))
        #expect(canvas.node(withID: "b")?.color == nil)
        #expect(canvas.edge(withID: "bc")?.color == .preset(.purple))
        #expect(canvas.text.contains(#""x":40,"y":40,"width":200,"height":100,"color":"6"}"#))
        #expect(canvas.text.contains(#"{"id":"b","type":"file","file":"Notas/B.md","x":300,"y":200,"width":250,"height":150}"#))
        #expect(canvas.text.contains(#""toSide":"left","color":"6","label":"fonte"}"#))

        canvas.setColor(.rgb(red: 255, green: 128, blue: 0), of: ["c"])
        #expect(canvas.text.contains(##""width":300,"height":200,"color":"#ff8000"}"##))
    }

    @Test func setsAndClearsEdgeLabels() throws {
        var canvas = try CanvasFile(parsing: board)
        canvas.setLabel("detalha", ofEdge: "ab")
        canvas.setLabel("  ", ofEdge: "bc")
        #expect(canvas.edge(withID: "ab")?.label == "detalha")
        #expect(canvas.edge(withID: "bc")?.label == nil)
        #expect(canvas.text.contains(#""toSide":"left","weight":2,"label":"detalha"}"#))
        #expect(canvas.text.contains(#"{"id":"bc","fromNode":"b","fromSide":"right","toNode":"c","toSide":"left"}"#))
    }

    @Test func setsTheLineDirection() throws {
        var canvas = try CanvasFile(parsing: board)
        #expect(canvas.edge(withID: "ab")?.direction == .unidirectional)
        canvas.setDirection(.bidirectional, ofEdges: ["ab"])
        canvas.setDirection(.nondirectional, ofEdges: ["bc"])
        // The ends go after the sides, where Obsidian writes them.
        #expect(canvas.text.contains(#""toSide":"left","fromEnd":"arrow","weight":2}"#))
        #expect(canvas.text.contains(#""toSide":"left","toEnd":"none","label":"fonte"}"#))

        canvas.setDirection(.unidirectional, ofEdges: ["ab", "bc"])
        #expect(canvas.text == board)

        // One arrow at the start is one way already, and stays as it is.
        var reversed = CanvasEdge(id: "r", from: .init(node: "a", shape: .arrow), to: .init(node: "b", shape: .none))
        #expect(reversed.direction == .unidirectional)
        reversed.direction = .unidirectional
        #expect(reversed.from.shape == .arrow && reversed.to.shape == .none)
        reversed.direction = .bidirectional
        #expect(reversed.from.shape == .arrow && reversed.to.shape == .arrow)
    }

    @Test func convertsATextCardToAFileCard() throws {
        var canvas = try CanvasFile(parsing: board)
        canvas.setContent(.file("Notas/A.md", subpath: nil), ofNode: "a")
        #expect(canvas.text.contains(#"{"id":"a","type":"file","file":"Notas/A.md","shape":"pill","x":40,"y":40,"width":200,"height":100}"#))
    }

    @Test func narrowsAFileCardToAHeadingAfterItsFile() throws {
        var canvas = try CanvasFile(parsing: board)
        canvas.setContent(.file("Notas/B.md", subpath: "#Plano"), ofNode: "b")
        #expect(canvas.text.contains(##"{"id":"b","type":"file","file":"Notas/B.md","subpath":"#Plano","x":300,"y":200,"width":250,"height":150,"color":"2"}"##))
        canvas.setContent(.file("Notas/C.md", subpath: nil), ofNode: "b")
        #expect(canvas.text.contains(#"{"id":"b","type":"file","file":"Notas/C.md","x":300,"y":200,"width":250,"height":150,"color":"2"}"#))
    }

    @Test func renamesAGroupAndSetsItsBackground() throws {
        var canvas = try CanvasFile(parsing: board)
        canvas.setContent(.group(label: "Fase 2", background: "Anexos/fundo.png", backgroundStyle: .repeat), ofNode: "g")
        #expect(canvas.text.contains(#"{"id":"g","type":"group","x":0,"y":0,"width":600,"height":400,"label":"Fase 2","background":"Anexos/fundo.png","backgroundStyle":"repeat"}"#))
        canvas.setContent(.group(label: nil, background: nil, backgroundStyle: nil), ofNode: "g")
        #expect(canvas.text.contains(#"{"id":"g","type":"group","x":0,"y":0,"width":600,"height":400}"#))
    }

    @Test func picksTheSideNearestAPoint() {
        let node = CanvasNode(id: "n", content: .text(""), x: 0, y: 0, width: 200, height: 100)
        #expect(node.side(nearest: CGPoint(x: 100, y: -30)) == .top)
        #expect(node.side(nearest: CGPoint(x: 190, y: 50)) == .right)
        #expect(node.side(nearest: CGPoint(x: 100, y: 90)) == .bottom)
        #expect(node.side(nearest: CGPoint(x: -40, y: 10)) == .left)
        #expect(CanvasSide.left.opposite == .right && CanvasSide.top.opposite == .bottom)
    }
}

@Suite struct CanvasLayoutTests {
    private func card(_ id: String, _ x: Int, _ y: Int, _ width: Int = 100, _ height: Int = 100) -> CanvasNode {
        CanvasNode(id: id, content: .text(id), x: x, y: y, width: width, height: height)
    }

    @Test func alignsCardsToTheSidesAndMiddlesOfTheSelection() {
        let canvas = CanvasFile(nodes: [card("a", 0, 0, 100, 50), card("b", 200, 100, 50, 100), card("c", 50, 300, 200, 20)])
        let ids: Set<String> = ["a", "b", "c"]
        func aligned(_ alignment: CanvasAlignment) -> [[Int]] {
            var copy = canvas
            copy.align(ids, alignment)
            return copy.nodes.map(\.box)
        }
        #expect(aligned(.left) == [[0, 0, 100, 50], [0, 100, 50, 100], [0, 300, 200, 20]])
        #expect(aligned(.right) == [[150, 0, 100, 50], [200, 100, 50, 100], [50, 300, 200, 20]])
        #expect(aligned(.center) == [[75, 0, 100, 50], [100, 100, 50, 100], [25, 300, 200, 20]])
        #expect(aligned(.top) == [[0, 0, 100, 50], [200, 0, 50, 100], [50, 0, 200, 20]])
        #expect(aligned(.bottom) == [[0, 270, 100, 50], [200, 220, 50, 100], [50, 300, 200, 20]])
        #expect(aligned(.middle) == [[0, 135, 100, 50], [200, 110, 50, 100], [50, 150, 200, 20]])

        // One card has nothing to line up with.
        var single = canvas
        single.align(["b"], .left)
        #expect(single == canvas)
    }

    @Test func alignsAGroupWithWhatItHolds() {
        let group = CanvasNode(id: "g", content: .group(label: nil, background: nil, backgroundStyle: nil), x: 300, y: 0, width: 200, height: 200)
        var canvas = CanvasFile(nodes: [group, card("in", 320, 20), card("out", 0, 500)])
        canvas.align(["g", "in", "out"], .left)
        // `in` moves with its group rather than on its own.
        #expect(canvas.nodes.map(\.box) == [[0, 0, 200, 200], [20, 20, 100, 100], [0, 500, 100, 100]])
    }

    @Test func distributesTheSpaceBetweenCardsEvenly() {
        var canvas = CanvasFile(nodes: [card("a", 0, 0), card("c", 500, 0, 100), card("b", 130, 40, 50)])
        canvas.distribute(["a", "b", "c"], along: .horizontal)
        // 600 wide, 250 of it cards: 175 between each.
        #expect(canvas.nodes.map(\.box) == [[0, 0, 100, 100], [500, 0, 100, 100], [275, 40, 50, 100]])

        var vertical = CanvasFile(nodes: [card("a", 0, 0), card("b", 0, 50), card("c", 0, 400)])
        vertical.distribute(["a", "b", "c"], along: .vertical)
        #expect(vertical.nodes.map(\.y) == [0, 200, 400])

        var two = CanvasFile(nodes: [card("a", 0, 0), card("b", 300, 0)])
        two.distribute(["a", "b"], along: .horizontal)
        #expect(two.nodes.map(\.x) == [0, 300])
    }

    @Test func arrangesCardsInARowAColumnAndAGrid() {
        let canvas = CanvasFile(nodes: [card("c", 400, 300, 100, 60), card("a", 10, 20, 80, 40), card("b", 200, 0, 120, 100), card("d", 50, 500)])
        let ids: Set<String> = ["a", "b", "c", "d"]

        var row = canvas
        row.arrange(ids, .row)
        // Left to right in the order they were: a, d, b, c, from the top-left of the selection.
        #expect(row.nodes.map(\.box) == [[370, 0, 100, 60], [10, 0, 80, 40], [230, 0, 120, 100], [110, 0, 100, 100]])

        var column = canvas
        column.arrange(ids, .column)
        // Top to bottom: b, a, c, d.
        #expect(column.nodes.map(\.box) == [[10, 180, 100, 60], [10, 120, 80, 40], [10, 0, 120, 100], [10, 260, 100, 100]])

        var grid = canvas
        grid.arrange(ids, .grid)
        // Two columns, in reading order: b, a / c, d. Columns are 120 and 100 wide, rows 100 and 100 tall.
        #expect(grid.nodes.map(\.box) == [[10, 120, 100, 60], [150, 0, 80, 40], [10, 0, 120, 100], [150, 120, 100, 100]])
    }
}

@Suite struct CanvasHandleTests {
    private let frame = CGRect(x: 0, y: 0, width: 200, height: 100)

    @Test func findsTheSideOrCornerUnderThePoint() {
        #expect(CanvasHandle.at(CGPoint(x: 1, y: 2), of: frame, tolerance: 6) == .topLeft)
        #expect(CanvasHandle.at(CGPoint(x: 203, y: 104), of: frame, tolerance: 6) == .bottomRight)
        #expect(CanvasHandle.at(CGPoint(x: 10, y: 98), of: frame, tolerance: 6) == .bottomLeft)
        #expect(CanvasHandle.at(CGPoint(x: 100, y: -4), of: frame, tolerance: 6) == .top)
        #expect(CanvasHandle.at(CGPoint(x: 198, y: 50), of: frame, tolerance: 6) == .right)
        #expect(CanvasHandle.at(CGPoint(x: 100, y: 50), of: frame, tolerance: 6) == nil)
        #expect(CanvasHandle.at(CGPoint(x: 300, y: 50), of: frame, tolerance: 6) == nil)
        #expect(CanvasHandle.topRight.isCorner && !CanvasHandle.left.isCorner)
    }

    /// The share of the card where a press moves it rather than resizing it, sampled on a grid of points.
    private func movableShare(of card: CGRect, zoom: CGFloat) -> Double {
        let tolerance = CanvasHandle.reach(5, zoom: zoom, in: card)
        var movable = 0, total = 0
        for x in stride(from: card.minX + 0.5, to: card.maxX, by: 1) {
            for y in stride(from: card.minY + 0.5, to: card.maxY, by: 1) {
                total += 1
                if CanvasHandle.at(CGPoint(x: x, y: y), of: card, tolerance: tolerance) == nil { movable += 1 }
            }
        }
        return Double(movable) / Double(total)
    }

    @Test(arguments: CanvasViewport.zoomLevels)
    func leavesTheMiddleOfACardToMoveItAtAnyZoom(zoom: CGFloat) {
        for card in [CGRect(origin: .zero, size: CanvasNode.textCardSize), CGRect(origin: .zero, size: CanvasNode.minimumSize)] {
            let center = CGPoint(x: card.midX, y: card.midY)
            #expect(CanvasHandle.at(center, of: card, tolerance: CanvasHandle.reach(5, zoom: zoom, in: card)) == nil)
            // A connection handle sits on each side's middle, and doesn't reach the center either.
            #expect(CanvasHandle.reach(8, zoom: zoom, in: card) < min(card.width, card.height) / 2)
            #expect(movableShare(of: card, zoom: zoom) >= 0.4, "zoom \(zoom), card \(card.size)")
        }
    }

    @Test func keepsTheBorderAsWideOnScreenAsItCan() {
        let card = CGRect(origin: .zero, size: CanvasNode.textCardSize)
        #expect(CanvasHandle.reach(5, zoom: 1, in: card) == 5)
        #expect(CanvasHandle.reach(5, zoom: 0.5, in: card) == 10)
        #expect(CanvasHandle.reach(5, zoom: 2, in: CGRect(origin: .zero, size: CanvasNode.minimumSize)) == 2.5)
    }

    @Test func resizesFromASideOrACorner() {
        let minimum = CanvasNode.minimumSize
        #expect(CanvasHandle.right.resizing(frame, by: CGSize(width: 50, height: 30), keepingRatio: false, minimum: minimum)
            == CGRect(x: 0, y: 0, width: 250, height: 100))
        #expect(CanvasHandle.topLeft.resizing(frame, by: CGSize(width: 20, height: -10), keepingRatio: false, minimum: minimum)
            == CGRect(x: 20, y: -10, width: 180, height: 110))
        // It stops at the minimum size, with the opposite side where it was.
        #expect(CanvasHandle.left.resizing(frame, by: CGSize(width: 500, height: 0), keepingRatio: false, minimum: minimum)
            == CGRect(x: 150, y: 0, width: 50, height: 100))
    }

    @Test func keepsTheRatioWithShift() {
        let minimum = CanvasNode.minimumSize
        // The corner follows the axis that moved further, and the opposite corner stays.
        #expect(CanvasHandle.bottomRight.resizing(frame, by: CGSize(width: 200, height: 10), keepingRatio: true, minimum: minimum)
            == CGRect(x: 0, y: 0, width: 400, height: 200))
        #expect(CanvasHandle.topLeft.resizing(frame, by: CGSize(width: 0, height: -100), keepingRatio: true, minimum: minimum)
            == CGRect(x: -200, y: -100, width: 400, height: 200))
        // A side carries the other dimension from its middle.
        #expect(CanvasHandle.right.resizing(frame, by: CGSize(width: 200, height: 0), keepingRatio: true, minimum: minimum)
            == CGRect(x: 0, y: -50, width: 400, height: 200))
    }
}

@Suite struct CanvasSnappingTests {
    private let others = [CGRect(x: 300, y: 0, width: 200, height: 100)]

    @Test func snapsToTheGrid() {
        let snapping = CanvasSnapping(toGrid: true, toObjects: false, tolerance: 8)
        let move = snapping.move(CGRect(x: 0, y: 0, width: 100, height: 50), by: CGSize(width: 27, height: -9), among: others)
        #expect(move.translation == CGSize(width: 20, height: -0))
        #expect(move.guides.isEmpty)

        let off = CanvasSnapping(toGrid: false, toObjects: false, tolerance: 8)
        #expect(off.move(CGRect(x: 0, y: 0, width: 100, height: 50), by: CGSize(width: 27, height: -9), among: others).translation
            == CGSize(width: 27, height: -9))
    }

    @Test func linesUpWithOtherCardsBeforeTheGrid() {
        let snapping = CanvasSnapping(toGrid: true, toObjects: true, tolerance: 8)
        // The card's top comes within 5 of the other card's. Across, nothing is close, so the grid takes it.
        let move = snapping.move(CGRect(x: 0, y: 0, width: 100, height: 50), by: CGSize(width: 33, height: 5), among: others)
        #expect(move.translation == CGSize(width: 40, height: 0))
        // Its top lines up with the other card's top, and its bottom with that card's middle.
        #expect(move.guides == [
            CanvasSnapping.Guide(axis: .horizontal, position: 0, start: 40, end: 500),
            CanvasSnapping.Guide(axis: .horizontal, position: 50, start: 40, end: 500),
        ])

        // Its right side meets the other card's left side.
        let side = snapping.move(CGRect(x: 0, y: 200, width: 100, height: 50), by: CGSize(width: 196, height: 0), among: others)
        #expect(side.translation == CGSize(width: 200, height: 0))
        #expect(side.guides == [CanvasSnapping.Guide(axis: .vertical, position: 300, start: 0, end: 250)])

        // Middles line up too.
        let middle = snapping.move(CGRect(x: 0, y: 200, width: 100, height: 50), by: CGSize(width: 347, height: 0), among: others)
        #expect(middle.translation.width == 350)
    }

    @Test func snapsTheSidesAResizeMoves() {
        let snapping = CanvasSnapping(toGrid: true, toObjects: true, tolerance: 8)
        let (frame, guides) = snapping.resize(CGRect(x: 0, y: 0, width: 295, height: 47), by: .bottomRight, among: others, minimum: CanvasNode.minimumSize)
        // The right side meets the other card's left, and the bottom its middle.
        #expect(frame == CGRect(x: 0, y: 0, width: 300, height: 50))
        #expect(guides.contains(CanvasSnapping.Guide(axis: .vertical, position: 300, start: 0, end: 100)))
        // The minimum size wins over a snap that would make the card smaller.
        let (small, _) = snapping.resize(CGRect(x: 0, y: 0, width: 52, height: 31), by: .right, among: [], minimum: CanvasNode.minimumSize)
        #expect(small.width == 60)
        let gridOnly = CanvasSnapping(toGrid: true, toObjects: false, tolerance: 8)
        #expect(gridOnly.resize(CGRect(x: 0, y: 0, width: 45, height: 31), by: .right, among: [], minimum: CanvasNode.minimumSize).frame.width == 50)
    }
}

@Suite struct CanvasMarqueeTests {
    @Test func selectsCardsTheBoxTouchesAndGroupsItHoldsWhole() throws {
        let canvas = try CanvasFile(parsing: board)
        // A box inside the group touches `a` but holds only part of the group.
        #expect(canvas.nodes(selectedBy: CGRect(x: 10, y: 10, width: 100, height: 100)).map(\.id) == ["a"])
        #expect(canvas.nodes(selectedBy: CGRect(x: -10, y: -10, width: 1200, height: 500)).map(\.id) == ["g", "a", "b", "c"])
        #expect(canvas.nodes(selectedBy: CGRect(x: 2000, y: 0, width: 10, height: 10)).isEmpty)
    }
}
