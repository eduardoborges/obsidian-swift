import Foundation
import Testing
import Yams
@testable import VaultKit

/// Reads a note's properties the way bases do.
private func properties(_ note: String) throws -> [String: BaseValue] {
    guard let frontmatter = Frontmatter.find(in: note) else { return [:] }
    let yaml = try Yams.load(yaml: String(note[frontmatter.yamlRange])) as? [String: Any] ?? [:]
    return yaml.mapValues { BaseValue(yaml: $0) }
}

/// Sets `key` and checks what matters for compatibility: the key reads back as `value`, every other
/// property reads back unchanged, and the body is byte for byte the same.
@discardableResult
private func set(_ key: String, to value: BaseValue, in note: String, sourceLocation: SourceLocation = #_sourceLocation) throws -> String {
    let edited = PropertyWriter.setting(key, to: value, in: note)
    var expected = try properties(note)
    expected[key] = value
    #expect(try properties(edited) == expected, sourceLocation: sourceLocation)
    #expect(Frontmatter.body(of: edited) == Frontmatter.body(of: note), sourceLocation: sourceLocation)
    return edited
}

@Suite struct PropertyWriterTests {
    let note = "---\ntitle: Duna\npaginas: 412\nlido: false\n---\n# Duna\n"

    @Test func replacesOnlyThatLine() throws {
        #expect(try set("paginas", to: .number(500), in: note) == "---\ntitle: Duna\npaginas: 500\nlido: false\n---\n# Duna\n")
        #expect(try set("lido", to: .bool(true), in: note) == "---\ntitle: Duna\npaginas: 412\nlido: true\n---\n# Duna\n")
    }

    @Test func clearingKeepsTheKey() throws {
        #expect(try set("paginas", to: .null, in: note) == "---\ntitle: Duna\npaginas:\nlido: false\n---\n# Duna\n")
    }

    @Test func addsAMissingKeyLast() throws {
        #expect(try set("nota", to: .number(4.5), in: note) == "---\ntitle: Duna\npaginas: 412\nlido: false\nnota: 4.5\n---\n# Duna\n")
        #expect(try set("nota", to: .number(5), in: "---\n---\nTexto") == "---\nnota: 5\n---\nTexto")
    }

    @Test func createsFrontmatterWhenThereIsNone() throws {
        #expect(try set("lido", to: .bool(true), in: "# Nota\nTexto\n") == "---\nlido: true\n---\n# Nota\nTexto\n")
    }

    @Test func replacesBlockListsAtEitherIndent() throws {
        let indented = "---\ntags:\n  - a\n  - b\nautor: X\n---\n"
        #expect(try set("tags", to: .list([.string("c")]), in: indented) == "---\ntags:\n  - c\nautor: X\n---\n")
        #expect(try set("tags", to: .string("c"), in: indented) == "---\ntags: c\nautor: X\n---\n")

        let flush = "---\ntags:\n- a\n- b\nautor: X\n---\n"
        #expect(try set("tags", to: .list([.string("c"), .string("d")]), in: flush) == "---\ntags:\n  - c\n  - d\nautor: X\n---\n")
    }

    @Test func replacesFlowListsAndMultilineStrings() throws {
        #expect(try set("autor", to: .string("C"), in: "---\nautor: [A, B]\nano: 1965\n---\n") == "---\nautor: C\nano: 1965\n---\n")
        #expect(try set("autor", to: .list([.string("A")]), in: "---\nautor: B\n---\n") == "---\nautor:\n  - A\n---\n")
        #expect(try set("resumo", to: .string("curto"), in: "---\nresumo: |\n  linha 1\n\n  linha 2\nautor: X\n---\n") == "---\nresumo: curto\nautor: X\n---\n")
    }

    @Test func keepsCommentsQuotedKeysAndNestedKeys() throws {
        #expect(try set("nota", to: .number(5), in: "---\nnota: 4 # de 5\n---\n") == "---\nnota: 5 # de 5\n---\n")
        #expect(try set("nota", to: .null, in: "---\nnota: \"a # b\" # fim\n---\n") == "---\nnota: # fim\n---\n")
        #expect(try set("data de início", to: .date(BaseDates.parse("2026-12-01")!), in: "---\n\"data de início\": 2026-11-01\n---\n")
            == "---\n\"data de início\": 2026-12-01\n---\n")
        // Only the top-level key changes, not one nested under another property.
        #expect(try set("paginas", to: .number(3), in: "---\nmeta:\n  paginas: 1\npaginas: 2\n---\n") == "---\nmeta:\n  paginas: 1\npaginas: 3\n---\n")
        #expect(try set("a:b", to: .number(2), in: "---\na:b: 1\n---\n") == "---\na:b: 2\n---\n")
    }

    @Test func keepsWindowsLineBreaks() throws {
        let crlf = "---\r\ntitle: A\r\nn: 1\r\n---\r\nbody\r\n"
        #expect(try set("n", to: .number(2), in: crlf) == "---\r\ntitle: A\r\nn: 2\r\n---\r\nbody\r\n")
        #expect(try set("tags", to: .list([.string("x")]), in: crlf) == "---\r\ntitle: A\r\nn: 1\r\ntags:\r\n  - x\r\n---\r\nbody\r\n")
    }

    @Test func quotesTextThatYAMLWouldReadAsSomethingElse() throws {
        let tricky = [
            "true", "No", "null", "~", "450", "-3", "4.5", ".5", "1_000", "0x1F", "2026-11-29", "10:30", ".inf",
            "a: b", "a #b", "#tag", "- item", "[[Duna]]", "{x}", "?q", "!bang", "|pipe", ">gt", "*star", "&amp",
            "'single", "\"double", "%pct", "@at", "`tick", " lead", "trail ", "", "multi\nline", "tab\there",
            "back\\slash", "fim:", "C#", "say \"hi\"", "ação", "Tolkien, J.R.R.", "3 kg", "2026 planos",
        ]
        for text in tricky {
            let edited = PropertyWriter.setting("k", to: .string(text), in: "---\n---\n")
            let loaded = try Yams.load(yaml: String(edited[Frontmatter.find(in: edited)!.yamlRange])) as? [String: Any]
            #expect(loaded?["k"] as? String == text, "\(text) was written as \(edited)")
        }
        // Plain where it's safe, so the file looks like one Obsidian wrote.
        #expect(PropertyWriter.setting("k", to: .string("Frank Herbert"), in: "") == "---\nk: Frank Herbert\n---\n")
        #expect(PropertyWriter.setting("k", to: .string("3 kg"), in: "") == "---\nk: 3 kg\n---\n")
        // Yams reads `+.5` as text, but Obsidian reads YAML 1.2, where it's a number.
        #expect(PropertyWriter.setting("k", to: .string("+.5"), in: "") == "---\nk: \"+.5\"\n---\n")
    }

    @Test func writesNumbersDatesAndLinksTheWayObsidianDoes() throws {
        #expect(YAMLText.scalar(.number(450)) == "450")
        #expect(YAMLText.scalar(.number(-3)) == "-3")
        #expect(YAMLText.scalar(.number(0.1)) == "0.1")
        #expect(YAMLText.scalar(.number(0.00001)) == "0.00001")
        #expect(YAMLText.scalar(.date(BaseDates.parse("2026-11-29")!)) == "2026-11-29")
        #expect(YAMLText.scalar(.date(BaseDates.parse("2026-11-29 10:30")!)) == "2026-11-29T10:30:00")
        #expect(YAMLText.scalar(.link("Duna")) == "\"[[Duna]]\"")

        try set("inicio", to: .date(BaseDates.parse("2026-11-29 10:30")!), in: note)
        try set("serie", to: .link("Duna"), in: note)
        try set("relacionados", to: .list([.link("Duna"), .string("livro solto")]), in: note)
    }
}

@Suite struct PropertyTypeTests {
    @Test func readsTypedText() throws {
        #expect(try PropertyType.number.value(from: " 4,5 ") == .number(4.5))
        #expect(try PropertyType.number.value(from: "1200") == .number(1200))
        #expect(try PropertyType.checkbox.value(from: "true") == .bool(true))
        #expect(try PropertyType.date.value(from: "2026-12-01") == .date(BaseDates.parse("2026-12-01")!))
        #expect(try PropertyType.text.value(from: "[[Duna]]") == .link("Duna"))
        #expect(try PropertyType.text.value(from: "  ") == .null)
        #expect(try PropertyType.list.value(from: "a, [[B]], ,c") == .list([.string("a"), .link("B"), .string("c")]))
        #expect(try PropertyType.tags.value(from: "#ficcao, classico") == .list([.string("ficcao"), .string("classico")]))
    }

    @Test func rejectsTextOfTheWrongType() {
        #expect(throws: BaseError.self) { try PropertyType.number.value(from: "muitas") }
        #expect(throws: BaseError.self) { try PropertyType.number.value(from: "inf") }
        #expect(throws: BaseError.self) { try PropertyType.date.value(from: "amanhã") }
        #expect(throws: BaseError.self) { try PropertyType.checkbox.value(from: "talvez") }
    }

    @Test func editingTextReadsBackToTheSameValue() throws {
        let values: [(BaseValue, PropertyType)] = [
            (.number(412), .number), (.number(4.5), .number), (.date(BaseDates.parse("2026-08-15")!), .date),
            (.date(BaseDates.parse("2026-08-15 09:05")!), .dateTime), (.link("Duna"), .text), (.string("Frank Herbert"), .text),
            (.list([.string("ficcao"), .string("classico")]), .tags), (.bool(true), .checkbox),
        ]
        for (value, type) in values {
            #expect(try type.value(from: value.editingText) == value, "\(value.editingText)")
        }
    }

    @Test func onlyValuesThatSurviveEditingCanBeEdited() {
        #expect(BaseValue.list([.link("A"), .string("B")]).survivesEditing(forKey: "relacionados"))
        // List items come back as text, so a number in a list would turn into "3".
        #expect(!BaseValue.list([.string("B"), .number(3)]).survivesEditing(forKey: "relacionados"))
        // Commas separate list items, so an item with a comma would come back as two.
        #expect(!BaseValue.list([.string("Tolkien, J.R.R."), .string("B")]).survivesEditing(forKey: "autores"))
        #expect(!BaseValue.object(["a": .number(1)]).survivesEditing(forKey: "meta"))
        #expect(BaseValue.date(BaseDates.parse("2026-11-29 10:30:15")!).survivesEditing(forKey: "inicio"))

        // A link keeps only its target, so one with a heading or an alias can't be written back.
        #expect(BaseValue.writesBackExactly(["[[A]]", "texto", 3, true]))
        #expect(!BaseValue.writesBackExactly("[[Nota#Seção|Apelido]]"))
        #expect(!BaseValue.writesBackExactly(["[[A|x]]", "Tolkien, J.R.R.", 3]))
    }

    @Test func infersTheTypeFromValues() {
        #expect(PropertyType.inferred(forKey: "paginas", from: [.number(1), .null, .number(2), .string("?")]) == .number)
        #expect(PropertyType.inferred(forKey: "lido", from: [.bool(true), .null]) == .checkbox)
        #expect(PropertyType.inferred(forKey: "tags", from: []) == .tags)
        #expect(PropertyType.inferred(forKey: "vazio", from: [.null]) == .text)
    }

    @Test func readsTypesDeclaredInTheVault() throws {
        let vault = FileManager.default.temporaryDirectory.appending(path: "types-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: vault.appending(path: ".obsidian"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: vault) }
        try Data(#"{"types": {"paginas": "number", "lido": "checkbox", "aliases": "aliases", "x": "unknown"}}"#.utf8)
            .write(to: vault.appending(path: ".obsidian/types.json"))
        #expect(PropertyType.declared(inVault: vault) == ["paginas": .number, "lido": .checkbox, "aliases": .list])
    }
}
