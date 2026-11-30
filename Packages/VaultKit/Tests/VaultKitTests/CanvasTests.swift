import Foundation
import Testing
@testable import VaultKit

/// Turns a test string's four-space indentation into the tabs Obsidian writes.
func tabbed(_ text: String) -> String {
    text.components(separatedBy: "\n").map { line in
        let spaces = line.prefix { $0 == " " }.count
        return String(repeating: "\t", count: spaces / 4) + line.dropFirst(spaces)
    }.joined(separator: "\n")
}

private extension CanvasNode {
    var box: [Int] { [x, y, width, height] }
}

/// `sample.canvas` from the JSON Canvas repository (github.com/obsidianmd/jsoncanvas, MIT license), as
/// Obsidian wrote it.
let specSample = tabbed(#"""
    {
        "nodes":[
            {"id":"754a8ef995f366bc","type":"group","x":-300,"y":-460,"width":610,"height":200,"label":"JSON Canvas"},
            {"id":"8132d4d894c80022","type":"file","file":"readme.md","x":-280,"y":-200,"width":570,"height":560,"color":"6"},
            {"id":"7efdbbe0c4742315","type":"file","file":"_site/logo.svg","x":-280,"y":-440,"width":217,"height":80},
            {"id":"59e896bc8da20699","type":"text","text":"Learn more:\n\n- [Apps](/docs/apps.md)\n- [Spec](spec/1.0.md)\n- [Github](https://github.com/obsidianmd/jsoncanvas)","x":40,"y":-440,"width":250,"height":160},
            {"id":"0ba565e7f30e0652","type":"file","file":"spec/1.0.md","x":360,"y":-400,"width":400,"height":400}
        ],
        "edges":[
            {"id":"6fa11ab87f90b8af","fromNode":"7efdbbe0c4742315","fromSide":"right","toNode":"59e896bc8da20699","toSide":"left"}
        ]
    }
    """#)

/// Every node type, both edge ends and keys the spec doesn't define, at every level.
let everyKindOfNode = tabbed(#"""
    {
        "nodes":[
            {"id":"g1","type":"group","backgroundStyle":"ratio","x":-400,"y":-300,"width":900,"height":600,"color":"#4a90d9","label":"Ideias","background":"Anexos/grafico-cargas.png"},
            {"id":"t1","type":"text","text":"# Olá\n\nUm *cartão* com \"aspas\" e uma\ttabulação.","x":-360,"y":-240,"width":300,"height":180,"color":"1"},
            {"id":"f1","type":"file","file":"Áreas/Saúde/Treino.md","subpath":"#Rotina","x":40,"y":-240,"width":400,"height":300},
            {"id":"l1","type":"link","url":"https://obsidian.md","x":40,"y":120,"width":400,"height":120,"color":"5","pluginKey":"kept"},
            {
                "id":"u1",
                "type":"embed-card",
                "x":600,
                "y":0,
                "width":200,
                "height":100,
                "settings":{
                    "zoom":2,
                    "tags":["a","b"]
                }
            }
        ],
        "edges":[
            {"id":"e1","fromNode":"t1","fromSide":"right","toNode":"f1","toSide":"left","label":"detalha"},
            {"id":"e2","fromNode":"f1","fromSide":"bottom","toNode":"l1","toSide":"top","fromEnd":"arrow","toEnd":"none","color":"4"},
            {"id":"e3","fromNode":"l1","toNode":"t1","weight":3}
        ],
        "metadata":{"version":"1.0"}
    }
    """#)

@Suite struct CanvasReadingTests {
    @Test func readsTheSpecSample() throws {
        let canvas = try CanvasFile(parsing: specSample)
        #expect(canvas.problems.isEmpty)
        #expect(canvas.nodes.map(\.id) == [
            "754a8ef995f366bc", "8132d4d894c80022", "7efdbbe0c4742315", "59e896bc8da20699", "0ba565e7f30e0652",
        ])

        let group = canvas.nodes[0]
        #expect(group.content == .group(label: "JSON Canvas", background: nil, backgroundStyle: nil))
        #expect(group.box == [-300, -460, 610, 200])
        #expect(canvas.nodes[1].content == .file("readme.md", subpath: nil))
        #expect(canvas.nodes[1].color == .preset(.purple))
        #expect(canvas.nodes[3].content == .text("Learn more:\n\n- [Apps](/docs/apps.md)\n- [Spec](spec/1.0.md)\n- [Github](https://github.com/obsidianmd/jsoncanvas)"))

        let edge = try #require(canvas.edges.first)
        #expect(edge.from == CanvasEdge.End(node: "7efdbbe0c4742315", side: .right, shape: .none))
        #expect(edge.to == CanvasEdge.End(node: "59e896bc8da20699", side: .left, shape: .arrow))
        #expect(edge.color == nil)
        #expect(edge.label == nil)
    }

    @Test func writesTheSpecSampleBackByteForByte() throws {
        #expect(try CanvasFile(parsing: specSample).text == specSample)
    }

    @Test func readsEveryKindOfNode() throws {
        let canvas = try CanvasFile(parsing: everyKindOfNode)
        #expect(canvas.problems == [.unknownNodeType(node: "u1", type: "embed-card")])
        #expect(canvas.nodes.map(\.content) == [
            .group(label: "Ideias", background: "Anexos/grafico-cargas.png", backgroundStyle: .ratio),
            .text("# Olá\n\nUm *cartão* com \"aspas\" e uma\ttabulação."),
            .file("Áreas/Saúde/Treino.md", subpath: "#Rotina"),
            .link("https://obsidian.md"),
            .unknown(type: "embed-card"),
        ])
        #expect(canvas.nodes.map(\.type) == ["group", "text", "file", "link", "embed-card"])
        #expect(canvas.nodes[4].width == 200)
        #expect(canvas.edges.map(\.from.shape) == [.none, .arrow, .none])
        #expect(canvas.edges.map(\.to.shape) == [.arrow, .none, .arrow])
        #expect(canvas.edges[2].from.side == nil)
        #expect(canvas.edges[0].label == "detalha")
    }

    @Test func writesEveryKindOfNodeBackByteForByte() throws {
        #expect(try CanvasFile(parsing: everyKindOfNode).text == everyKindOfNode)
    }

    @Test func keepsKeysInTheOrderTheyWereRead() throws {
        // Obsidian writes a node it just made with the frame first, and the type and text after it.
        let text = tabbed(#"""
            {
                "edges":[],
                "nodes":[
                    {"id":"a","x":0,"y":0,"width":250,"height":60,"type":"text","text":"Hi"}
                ]
            }
            """#)
        var canvas = try CanvasFile(parsing: text)
        #expect(canvas.text == text)

        canvas.nodes[0].content = .text("Hello")
        #expect(canvas.text == text.replacingOccurrences(of: #""Hi""#, with: #""Hello""#))
    }

    @Test(arguments: CanvasColor.Preset.allCases)
    func readsEveryPreset(preset: CanvasColor.Preset) throws {
        let canvas = try CanvasFile(parsing: #"{"nodes":[{"id":"a","type":"text","text":"","x":0,"y":0,"width":1,"height":1,"color":"\#(preset.rawValue)"}]}"#)
        #expect(canvas.nodes[0].color?.preset == preset)
        #expect(canvas.nodes[0].color?.rgb == nil)
        #expect(canvas.problems.isEmpty)
    }

    @Test func readsColors() {
        func rgb(_ rawValue: String) -> [UInt8]? {
            CanvasColor(rawValue: rawValue).rgb.map { [$0.red, $0.green, $0.blue] }
        }
        #expect(rgb("#FF0000") == [255, 0, 0])
        #expect(rgb("#0a0") == [0, 170, 0])
        #expect(rgb("#11223380") == [17, 34, 51])
        #expect(rgb("12, 34, 255") == [12, 34, 255])
        // Obsidian also reads these.
        #expect(rgb("ff0000") == [255, 0, 0])
        #expect(rgb("#f00f") == [255, 0, 0])
        #expect(rgb("rgb(255, 0, 0)") == [255, 0, 0])
        #expect(rgb("RGBA(1,2,3, 0.5)") == [1, 2, 3])
        #expect(CanvasColor(rawValue: " 3 ").preset == .yellow)
        // Digits alone name a preset, even ones that would read as hex.
        for unknown in ["0", "7", "01", "123456", "red", "hsl(0, 100%, 50%)", "#12345", "f00", "#ggg", "1, 2", "256, 0, 0", ""] {
            #expect(!CanvasColor(rawValue: unknown).isKnown, "\(unknown)")
        }
        #expect(CanvasColor.rgb(red: 255, green: 8, blue: 160).rawValue == "#ff08a0")
        #expect(CanvasColor.preset(.cyan).rawValue == "5")
    }

    @Test(arguments: CanvasSide.allCases)
    func readsEverySide(side: CanvasSide) throws {
        let canvas = try CanvasFile(parsing: #"""
            {"nodes":[{"id":"a","type":"text","text":"","x":0,"y":0,"width":1,"height":1}],
            "edges":[{"id":"e","fromNode":"a","fromSide":"\#(side.rawValue)","toNode":"a","toSide":"\#(side.rawValue)"}]}
            """#)
        #expect(canvas.edges[0].from.side == side)
        #expect(canvas.edges[0].to.side == side)
        #expect(canvas.problems.isEmpty)
    }

    @Test func keepsNodesInZOrder() throws {
        var canvas = try CanvasFile(parsing: everyKindOfNode)
        canvas.nodes.append(canvas.nodes.removeFirst())
        let reread = try CanvasFile(parsing: canvas.text)
        #expect(reread.nodes.map(\.id) == ["t1", "f1", "l1", "u1", "g1"])
        #expect(reread.text == canvas.text)
    }
}

@Suite struct CanvasProblemTests {
    @Test func anEmptyFileIsAnEmptyCanvas() throws {
        for text in ["", " \n", "\u{FEFF}"] {
            let canvas = try CanvasFile(parsing: text)
            #expect(canvas.nodes.isEmpty && canvas.edges.isEmpty && canvas.problems.isEmpty)
            #expect(canvas.canBeSaved)
        }
    }

    @Test func throwsForTextThatIsNotACanvas() {
        #expect(throws: CanvasError.invalidJSON(JSONParseError(message: "Unexpected character", line: 2, column: 11))) {
            try CanvasFile(parsing: "{\n\t\"nodes\":[,]}")
        }
        #expect(throws: CanvasError.notAnObject) { try CanvasFile(parsing: "[]") }
        #expect(throws: CanvasError.notAnObject) { try CanvasFile(parsing: "\"canvas\"") }
    }

    @Test func keepsWhatItCannotReadAndRefusesToSaveOverIt() throws {
        let canvas = try CanvasFile(parsing: #"""
            {"nodes":[{"id":"a","type":"text","text":"","x":0,"y":0,"width":1,"height":1},"oops",{"type":"text"}],
            "edges":{"id":"e"}}
            """#)
        #expect(canvas.nodes.map(\.id) == ["a"])
        #expect(canvas.problems == [
            .unreadableEntry(key: "nodes", index: 1),
            .unreadableEntry(key: "nodes", index: 2),
            .notAList(key: "edges"),
        ])
        #expect(!canvas.canBeSaved)

        let edges = try CanvasFile(parsing: #"{"edges":[{"id":"e","fromNode":"a"},{"fromNode":"a","toNode":"b"}]}"#)
        #expect(edges.edges.isEmpty)
        #expect(edges.problems == [.unreadableEntry(key: "edges", index: 0), .unreadableEntry(key: "edges", index: 1)])
    }

    @Test func readsInvalidValuesWithDefaultsAndWritesThemBackUntouched() throws {
        let text = tabbed(#"""
            {
                "nodes":[
                    {"id":"a","type":"text","x":"left","y":12.6,"color":"banana"},
                    {"id":"b","type":"file","file":7,"x":1e300,"y":-2.5,"width":10,"height":10,"color":4},
                    {"id":"c","type":"group","x":0,"y":0,"width":10,"height":10,"label":false,"backgroundStyle":"stretch"},
                    {"id":"d","x":0,"y":0,"width":10,"height":10}
                ],
                "edges":[
                    {"id":"e","fromNode":"a","fromSide":"middle","fromEnd":"circle","toNode":"gone","toEnd":3,"label":1}
                ]
            }
            """#)
        let canvas = try CanvasFile(parsing: text)
        #expect(canvas.problems == [
            .invalidValue(id: "a", key: "text"),
            .invalidValue(id: "a", key: "x"),
            .invalidValue(id: "a", key: "width"),
            .invalidValue(id: "a", key: "height"),
            .invalidValue(id: "b", key: "file"),
            .invalidValue(id: "b", key: "x"),
            .invalidValue(id: "b", key: "color"),
            .invalidValue(id: "c", key: "label"),
            .invalidValue(id: "c", key: "backgroundStyle"),
            .unknownNodeType(node: "d", type: ""),
            .invalidValue(id: "e", key: "fromSide"),
            .invalidValue(id: "e", key: "fromEnd"),
            .invalidValue(id: "e", key: "toEnd"),
            .invalidValue(id: "e", key: "label"),
            .missingNode(edge: "e", node: "gone"),
        ])
        #expect(canvas.canBeSaved)

        let a = canvas.nodes[0]
        #expect(a.content == .text(""))
        #expect(a.box == [0, 13, 100, 100])
        #expect(a.color?.rawValue == "banana")
        // Rounded half up, as Math.round does.
        #expect(canvas.nodes[1].y == -2)
        #expect(canvas.nodes[1].color == nil)
        #expect(canvas.nodes[2].content == .group(label: nil, background: nil, backgroundStyle: nil))
        #expect(canvas.edges[0].from == CanvasEdge.End(node: "a", side: nil, shape: .none))
        #expect(canvas.edges[0].to.shape == .arrow)

        #expect(canvas.text == text)
        var moved = canvas
        moved.nodes[1].x = 5
        #expect(moved.text == text.replacingOccurrences(of: #""x":1e300"#, with: #""x":5"#))
    }

    @Test func readsValuesAsLooselyAsObsidian() throws {
        // A `null` opens a block, as Obsidian writes it.
        let text = tabbed(#"""
            {
                "nodes":[
                    {"id":"a","type":"file","file":"A.md","x":"120","y":" -40.5 ","width":250,"height":60,"color":""},
                    {
                        "id":"b",
                        "type":"file",
                        "file":"B.md",
                        "subpath":null,
                        "x":0,
                        "y":0,
                        "width":10,
                        "height":10,
                        "color":null
                    },
                    {"id":"c","type":"text","text":"","x":0,"y":0,"width":10,"height":10,"color":"0"},
                    {"id":"d","type":"text","text":"","x":0,"y":0,"width":10,"height":10,"color":"red"}
                ],
                "edges":[
                    {
                        "id":"e",
                        "fromNode":"a",
                        "fromSide":null,
                        "fromEnd":null,
                        "toNode":"b",
                        "toEnd":null,
                        "color":null
                    },
                    {"id":"f","fromNode":"c","toNode":"d","label":""}
                ]
            }
            """#)
        let canvas = try CanvasFile(parsing: text)
        #expect(canvas.problems.isEmpty)
        #expect(canvas.nodes[0].box == [120, -40, 250, 60])
        #expect(canvas.nodes[1].content == .file("B.md", subpath: nil))
        #expect(canvas.nodes.map(\.color?.rawValue) == [nil, nil, "0", "red"])
        #expect(canvas.nodes[2].color?.isKnown == false)
        #expect(canvas.edges[0].from == CanvasEdge.End(node: "a", side: nil, shape: .none))
        #expect(canvas.edges[0].to == CanvasEdge.End(node: "b", side: nil, shape: .arrow))
        #expect(canvas.edges[0].color == nil)
        #expect(canvas.edges[1].label == nil)

        #expect(canvas.text == text)
        var moved = canvas
        moved.nodes[3].x = 5
        #expect(moved.text == text.replacingOccurrences(of: #""id":"d","type":"text","text":"","x":0"#, with: #""id":"d","type":"text","text":"","x":5"#))
        moved.nodes[0].x = 130
        #expect(moved.text.contains(#""x":130,"y":" -40.5 ""#))
    }

    @Test func writesALoneSurrogateBackAsWritten() throws {
        // What Obsidian writes for a text cut in the middle of an emoji.
        let text = tabbed(#"""
            {
                "nodes":[
                    {"id":"a","type":"text","text":"cut \ud83d","x":0,"y":0,"width":250,"height":60},
                    {"id":"b","type":"text","text":"other","x":300,"y":0,"width":250,"height":60}
                ],
                "edges":[]
            }
            """#)
        var canvas = try CanvasFile(parsing: text)
        #expect(canvas.nodes[0].content == .text("cut \u{FFFD}"))
        #expect(canvas.text == text)
        canvas.nodes[1].x = 310
        #expect(canvas.text == text.replacingOccurrences(of: #""x":300"#, with: #""x":310"#))
        canvas.nodes[0].content = .text("cut")
        #expect(canvas.text.contains(#""text":"cut","#))
    }

    @Test func reportsDuplicateIDs() throws {
        let canvas = try CanvasFile(parsing: #"""
            {"nodes":[{"id":"a","type":"text","text":"","x":0,"y":0,"width":1,"height":1},
            {"id":"a","type":"text","text":"","x":0,"y":0,"width":1,"height":1}],
            "edges":[{"id":"e","fromNode":"a","toNode":"a"},{"id":"e","fromNode":"a","toNode":"a"}]}
            """#)
        #expect(canvas.problems == [.duplicateID("a"), .duplicateID("e")])
    }
}

@Suite struct CanvasWritingTests {
    @Test func writesANewCanvasAsObsidianDoes() {
        var canvas = CanvasFile(nodes: [
            CanvasNode(id: "g", content: .group(label: "Grupo", background: "fundo.png", backgroundStyle: .repeat), x: -20, y: -20, width: 400, height: 300, color: .preset(.red)),
            CanvasNode(id: "t", content: .text("Linha 1\nLinha 2"), x: 0, y: 0, width: 250, height: 60),
            CanvasNode(id: "f", content: .file("Bem-vindo.md", subpath: "#Início"), x: 300, y: 0, width: 400, height: 400, color: .rgb(red: 0, green: 128, blue: 255)),
            CanvasNode(id: "l", content: .link("https://example.com/a?b=1"), x: 0, y: 500, width: 400, height: 200),
        ])
        canvas.edges = [
            CanvasEdge(id: "e1", from: .init(node: "t", side: .right, shape: .none), to: .init(node: "f", side: .left, shape: .arrow)),
            CanvasEdge(
                id: "e2", from: .init(node: "f", side: .bottom, shape: .arrow), to: .init(node: "l", side: .top, shape: .none),
                color: .preset(.green), label: "veja"
            ),
        ]
        #expect(canvas.text == tabbed(#"""
            {
                "nodes":[
                    {"id":"g","type":"group","x":-20,"y":-20,"width":400,"height":300,"color":"1","label":"Grupo","background":"fundo.png","backgroundStyle":"repeat"},
                    {"id":"t","type":"text","text":"Linha 1\nLinha 2","x":0,"y":0,"width":250,"height":60},
                    {"id":"f","type":"file","file":"Bem-vindo.md","subpath":"#Início","x":300,"y":0,"width":400,"height":400,"color":"#0080ff"},
                    {"id":"l","type":"link","url":"https://example.com/a?b=1","x":0,"y":500,"width":400,"height":200}
                ],
                "edges":[
                    {"id":"e1","fromNode":"t","fromSide":"right","toNode":"f","toSide":"left"},
                    {"id":"e2","fromNode":"f","fromSide":"bottom","toNode":"l","toSide":"top","fromEnd":"arrow","toEnd":"none","color":"4","label":"veja"}
                ]
            }
            """#))
    }

    @Test func writesAnEmptyCanvasWithBothLists() {
        #expect(CanvasFile().text == "{\n\t\"nodes\":[],\n\t\"edges\":[]\n}")
    }

    @Test func leavesOutAListTheFileDidNotHaveWhileItIsEmpty() throws {
        var canvas = try CanvasFile(parsing: #"{"nodes":[{"id":"a","type":"text","text":"","x":0,"y":0,"width":1,"height":1}]}"#)
        #expect(canvas.text == "{\n\t\"nodes\":[\n\t\t{\"id\":\"a\",\"type\":\"text\",\"text\":\"\",\"x\":0,\"y\":0,\"width\":1,\"height\":1}\n\t]\n}")
        canvas.edges = [CanvasEdge(id: "e", from: .init(node: "a", shape: .none), to: .init(node: "a", shape: .arrow))]
        #expect(canvas.text.hasSuffix("\t],\n\t\"edges\":[\n\t\t{\"id\":\"e\",\"fromNode\":\"a\",\"toNode\":\"a\"}\n\t]\n}"))
    }

    @Test func changesOnlyTheValuesThatChanged() throws {
        var canvas = try CanvasFile(parsing: everyKindOfNode)
        canvas.nodes[1].x += 20
        canvas.nodes[1].color = nil
        canvas.nodes[3].color = .preset(.orange)
        canvas.nodes[4].y = 40
        canvas.edges[1].to.shape = .arrow
        canvas.edges[1].label = "novo"
        canvas.edges[2].from.side = .left
        canvas.nodes[0].content = .group(label: "Ideias", background: nil, backgroundStyle: nil)

        var expected = everyKindOfNode
        for (old, new) in [
            (#""backgroundStyle":"ratio","#, ""),
            (#","background":"Anexos/grafico-cargas.png""#, ""),
            (#""x":-360,"y":-240,"width":300,"height":180,"color":"1""#, #""x":-340,"y":-240,"width":300,"height":180"#),
            (#""color":"5","pluginKey":"kept""#, #""color":"2","pluginKey":"kept""#),
            ("\"y\":0,\n\t\t\t\"width\":200", "\"y\":40,\n\t\t\t\"width\":200"),
            (#""fromEnd":"arrow","toEnd":"none","color":"4""#, #""fromEnd":"arrow","color":"4","label":"novo""#),
            (#""toNode":"t1","weight":3"#, #""toNode":"t1","weight":3,"fromSide":"left""#),
        ] {
            #expect(expected.contains(old), "\(old)")
            expected = expected.replacingOccurrences(of: old, with: new)
        }
        #expect(canvas.text == expected)
    }

    @Test func keepsNumbersAsWrittenWhenTheyReadTheSame() throws {
        var canvas = try CanvasFile(parsing: #"{"nodes":[{"id":"a","type":"text","text":"","x":10.0,"y":-0,"width":2.5e2,"height":60}]}"#)
        canvas.nodes[0].height = 80
        #expect(canvas.text.contains(#"{"id":"a","type":"text","text":"","x":10.0,"y":-0,"width":2.5e2,"height":80}"#))
    }

    @Test func dropsTheOldTypesKeysWhenANodeChangesType() throws {
        var canvas = try CanvasFile(parsing: everyKindOfNode)
        canvas.nodes[1].content = .file("Ideias soltas.md", subpath: nil)
        canvas.nodes[2].content = .link("https://example.com")
        canvas.nodes[4].content = .text("Era desconhecido")
        let reread = try CanvasFile(parsing: canvas.text)
        #expect(reread.nodes[1].content == .file("Ideias soltas.md", subpath: nil))
        #expect(reread.nodes[2].content == .link("https://example.com"))
        #expect(reread.nodes[4].content == .text("Era desconhecido"))
        // The new content goes right after `type`, where Obsidian writes it.
        #expect(canvas.text.contains(#"{"id":"t1","type":"file","file":"Ideias soltas.md","x":-360,"y":-240,"width":300,"height":180,"color":"1"}"#))
        #expect(canvas.text.contains(#"{"id":"f1","type":"link","url":"https://example.com","x":40,"y":-240,"width":400,"height":300}"#))
        // The unknown type's own settings stay, as keys the app doesn't know.
        #expect(canvas.text.contains("\"type\":\"text\",\n\t\t\t\"text\":\"Era desconhecido\",\n\t\t\t\"x\":600"))
        #expect(canvas.text.contains("\t\t\t\t\"tags\":[\"a\",\"b\"]\n\t\t\t}\n\t\t}"))
    }

    @Test func writesNewEdgeEndsAndColorsAfterTheSides() throws {
        var canvas = try CanvasFile(parsing: everyKindOfNode)
        canvas.edges[2].to.shape = .none
        canvas.edges[2].color = .preset(.orange)
        #expect(canvas.text.contains(#"{"id":"e3","fromNode":"l1","toNode":"t1","toEnd":"none","color":"2","weight":3}"#))
        canvas.edges[0].from.shape = .arrow
        #expect(canvas.text.contains(#""toSide":"left","fromEnd":"arrow","label":"detalha"}"#))
    }
}
