import Foundation
import Testing
@testable import VaultKit

@Suite struct CanvasJSONTests {
    private func roundTrip(_ text: String) throws -> String {
        try JSONParser.parse(text).obsidianText
    }

    @Test func keepsKeyOrderAndNumbersAsWritten() throws {
        let value = try JSONParser.parse(#"{"z":1.50,"a":-0,"m":1e3,"b":[true,false,null]}"#)
        let object = try #require(value.object)
        #expect(object.members.map(\.key) == ["z", "a", "m", "b"])
        #expect(object["z"] == .number("1.50"))
        #expect(object["a"] == .number("-0"))
        #expect(object["m"]?.number == 1000)
        #expect(object["b"] == .array([.bool(true), .bool(false), .null]))
    }

    @Test func aRepeatedKeyKeepsItsPlaceAndTakesTheLastValue() throws {
        let object = try #require(try JSONParser.parse(#"{"a":1,"b":2,"a":3}"#).object)
        #expect(object.members.map(\.key) == ["a", "b"])
        #expect(object["a"] == .int(3))
    }

    @Test func keepsKeysThatDifferOnlyInNormalization() throws {
        let (composed, decomposed) = ("caf\u{E9}", "cafe\u{301}")
        let text = #"{"\#(composed)":1,"\#(decomposed)":2}"#
        let object = try #require(try JSONParser.parse(text).object)
        #expect(object.members.map { Array($0.key.unicodeScalars) } == [Array(composed.unicodeScalars), Array(decomposed.unicodeScalars)])
        #expect(object[composed] == .int(1))
        #expect(object[decomposed] == .int(2))
        #expect(try roundTrip(text) == text)
    }

    @Test func readsAnObjectWithManyKeysQuickly() throws {
        let count = 30_000
        let text = "{" + (0..<count).map { #""k\#($0)":\#($0)"# }.joined(separator: ",") + "}"
        var object: JSONObject?
        let time = try ContinuousClock().measure { object = try JSONParser.parse(text).object }
        #expect(object?.members.count == count)
        #expect(object?["k\(count - 1)"] == .int(count - 1))
        // Searching the keys before each new one took over 40 seconds in a debug build.
        #expect(time < .seconds(3))
    }

    @Test func readsEscapes() throws {
        let value = try JSONParser.parse(#""\"\\\/\b\f\n\r\t\u00e9\ud83d\ude00""#)
        #expect(value == .string("\"\\/\u{08}\u{0C}\n\r\té😀"))
    }

    @Test func keepsTheLiteralOfAStringWithALoneSurrogate() throws {
        for literal in [#"cut \ud83d"#, #"\udc00 and \u00e9"#, #"\ud83d\u0041"#] {
            let value = try JSONParser.parse("\"\(literal)\"")
            #expect(value.string?.contains("\u{FFFD}") == true)
            #expect(value.obsidianText == "\"\(literal)\"")
        }
    }

    @Test func skipsAByteOrderMark() throws {
        #expect(try JSONParser.parse("\u{FEFF} {}") == .object(JSONObject()))
    }

    @Test(arguments: [
        ("", "Unexpected end of the JSON at line 1, column 1"),
        ("{\n\t\"a\":}", "Unexpected character at line 2, column 6"),
        ("[1,]", "Unexpected character at line 1, column 4"),
        ("{\"é\":1 \"b\":2}", "Expected “}” at line 1, column 8"),
        ("01", "Unexpected text after the end of the JSON at line 1, column 2"),
        ("1.", "Invalid number at line 1, column 3"),
        ("\"a\nb\"", "Unescaped control character in a string at line 1, column 3"),
        ("\"\\x\"", "Invalid escape in a string at line 1, column 3"),
        ("\"\\u12g4\"", "Invalid \\u escape in a string at line 1, column 4"),
        ("{} {}", "Unexpected text after the end of the JSON at line 1, column 4"),
        ("tru", "Unexpected character at line 1, column 1"),
        ("{\"a\":1", "Unexpected end of the JSON at line 1, column 7"),
        ("\"open", "Unterminated string at line 1, column 6"),
    ])
    func reportsWhereTheJSONBreaks(text: String, message: String) {
        let error = #expect(throws: JSONParseError.self) { try JSONParser.parse(text) }
        #expect(error?.description == message)
    }

    @Test func refusesDeepNesting() {
        let deep = String(repeating: "[", count: JSONParser.maximumDepth + 1) + String(repeating: "]", count: JSONParser.maximumDepth + 1)
        #expect(throws: JSONParseError.self) { try JSONParser.parse(deep) }
        let allowed = String(repeating: "[", count: JSONParser.maximumDepth) + String(repeating: "]", count: JSONParser.maximumDepth)
        #expect(throws: Never.self) { try JSONParser.parse(allowed) }
    }

    @Test func writesScalarsArraysAndObjectsOfScalarsOnOneLine() throws {
        #expect(try roundTrip(#"  "a/b"  "#) == #""a/b""#)
        #expect(try roundTrip("[1, 2,\n 3]") == "[1,2,3]")
        #expect(try roundTrip(#"{ "a": "x", "b": 2, "c": true }"#) == #"{"a":"x","b":2,"c":true}"#)
        #expect(try roundTrip("[]") == "[]")
        #expect(try roundTrip("{}") == "{}")
        #expect(try roundTrip("null") == "null")
    }

    @Test func opensABlockForNestedValues() throws {
        let text = #"{"nodes":[{"id":"a","tags":["x","y"],"meta":{"k":1}},{"id":"b"}],"edges":[],"extra":{}}"#
        #expect(try roundTrip(text) == """
            {
            \t"nodes":[
            \t\t{
            \t\t\t"id":"a",
            \t\t\t"tags":["x","y"],
            \t\t\t"meta":{"k":1}
            \t\t},
            \t\t{"id":"b"}
            \t],
            \t"edges":[],
            \t"extra":{}
            }
            """)
    }

    @Test func treatsNullAsABlockValue() throws {
        #expect(try roundTrip(#"{"id":"a","x":null}"#) == "{\n\t\"id\":\"a\",\n\t\"x\":null\n}")
        #expect(try roundTrip("[null]") == "[\n\tnull\n]")
    }

    @Test func escapesStringsAsJavaScriptDoes() {
        #expect(OrderedJSON.quoted("\"\\\u{08}\u{0C}\n\r\t\u{01}\u{1F}") == #""\"\\\b\f\n\r\t\u0001\u001f""#)
        #expect(OrderedJSON.quoted("é/😀\u{2028}\u{7F}") == "\"é/😀\u{2028}\u{7F}\"")
    }

    @Test func setsKeysInPlaceAndAppendsNewOnes() {
        var object = JSONObject()
        object["a"] = .int(1)
        object["b"] = .int(2)
        object["a"] = .int(3)
        object["c"] = .int(4)
        object["b"] = nil
        object["missing"] = nil
        #expect(object.members.map(\.key) == ["a", "c"])
        #expect(object["a"] == .int(3))
    }
}
