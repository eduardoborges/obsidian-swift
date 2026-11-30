import Foundation
import Testing
@testable import VaultKit

@Suite struct NotePropertiesTests {
    @Test func keepsTheOrderTheKeysAreWrittenIn() {
        let properties = NoteProperties.read("---\nzeta: 1\nalfa: 2\nmeio: 3\nbeta: 4\n---\n")
        #expect(properties.properties.map(\.key) == ["zeta", "alfa", "meio", "beta"])
        #expect(!properties.isJSON)
        #expect(properties.problem == nil)
    }

    @Test func readsValuesAsYAMLDoesButKeepsTextAsText() {
        let text = """
        ---
        paginas: 412
        lido: false
        nota: 4.5
        inicio: 2026-11-30
        autor: "[[Frank Herbert|Herbert]]"
        site: https://obsidian.md
        codigo: "0561-07"
        vazio:
        ---
        """
        let properties = NoteProperties.read(text)
        #expect(properties["paginas"]?.value == .number(412))
        #expect(properties["lido"]?.value == .bool(false))
        #expect(properties["nota"]?.value == .number(4.5))
        #expect(properties["inicio"]?.value == .date(BaseDates.parse("2026-11-30")!))
        #expect(properties["autor"]?.value == .string("[[Frank Herbert|Herbert]]"))
        #expect(properties["site"]?.value == .string("https://obsidian.md"))
        #expect(properties["codigo"]?.value == .string("0561-07"))
        #expect(properties["vazio"]?.value == .null)
        #expect(properties["vazio"]?.values == [])
        #expect(properties["autor"]?.values == ["[[Frank Herbert|Herbert]]"])
    }

    /// Obsidian reads YAML 1.2, where these are text or plain decimals. YAML 1.1, Yams' default, reads `yes` and
    /// `on` as true, `10:30` as 630 in base 60, `0755` as octal and `1_000` as 1000.
    @Test func readsScalarsAsYAML12Does() {
        let properties = NoteProperties.read("""
        ---
        hora: 10:30
        ativo: yes
        nome: no
        feito: on
        cep: 01234
        modo: 0755
        mil: 1_000
        octal: 0o17
        hex: 0x1F
        verdade: True
        nada: ~
        decimal: -1.5e3
        ---
        """)
        #expect(properties["hora"]?.value == .string("10:30"))
        #expect(properties["ativo"]?.value == .string("yes"))
        #expect(properties["nome"]?.value == .string("no"))
        #expect(properties["feito"]?.value == .string("on"))
        #expect(properties["cep"]?.value == .number(1234))
        #expect(properties["modo"]?.value == .number(755))
        #expect(properties["mil"]?.value == .string("1_000"))
        #expect(properties["octal"]?.value == .number(15))
        #expect(properties["hex"]?.value == .number(31))
        #expect(properties["verdade"]?.value == .bool(true))
        #expect(properties["nada"]?.value == .null)
        #expect(properties["decimal"]?.value == .number(-1500))
    }

    @Test func readsJSONFrontmatter() {
        let properties = NoteProperties.read(#"---\n{"tags": ["a", "b"], "nota": 5, "titulo": "Duna"}\n---\n# Duna\n"#
            .replacingOccurrences(of: "\\n", with: "\n"))
        #expect(properties.isJSON)
        #expect(properties.properties.map(\.key) == ["tags", "nota", "titulo"])
        #expect(properties["tags"]?.value == .list([.string("a"), .string("b")]))
        #expect(properties["nota"]?.value == .number(5))
    }

    @Test func showsNestedMapsButDoesNotEditThem() {
        let properties = NoteProperties.read("---\nautor:\n  nome: Frank\n  ano: 1920\nlido: true\n---\n")
        #expect(properties["autor"]?.value == .object(["nome": .string("Frank"), "ano": .number(1920)]))
        #expect(properties["autor"]?.isEditable == false)
        #expect(properties["autor"]?.values == [])
        #expect(properties["lido"]?.isEditable == true)
        #expect(NoteProperties.read("---\nm: [[1, 2], 3]\n---\n")["m"]?.isEditable == false)
    }

    @Test func templatePlaceholdersReadAsEmptyMaps() {
        let properties = NoteProperties.read("---\ndata: {{date:YYYY-MM-DD}}\ntitulo: Guia\n---\n")
        #expect(properties.problem == nil)
        #expect(properties["data"]?.value == .object([:]))
        #expect(properties["titulo"]?.value == .string("Guia"))
    }

    /// A template's `{{frontmatter}}` reads as a map whose one key is another map. The panel can't show or write
    /// such a key, so the block shows as YAML, and an edit can't drop it.
    @Test func aKeyThatIsntTextIsAProblem() {
        let template = "---\n{{frontmatter}}\n---\nBody"
        let properties = NoteProperties.read(template)
        #expect(properties.problem != nil)
        #expect(properties.properties.isEmpty)
        #expect(PropertyWriter.applying(.add("k"), to: template).contains("{{frontmatter}}"))
        #expect(PropertyWriter.applying(.set("k", .number(1)), to: "---\n{a: 1, [b]: 2}\n---\n").contains("[b]: 2"))
    }

    @Test func mergedKeysGoWhereTheMergeSits() {
        let yaml = "base: &base {a: 1, b: 2}\nc: 3\n<<: *base\nb: 9\n"
        let properties = NoteProperties.read(yaml: yaml)
        #expect(properties.properties.map(\.key) == ["base", "c", "a", "b"])
        #expect(properties["b"]?.value == .number(9))
    }

    @Test func saysWhyItCantReadTheFrontmatter() {
        #expect(NoteProperties.read("---\ntitulo: [aberto\n---\n").problem != nil)
        #expect(NoteProperties.read("---\n- a\n- b\n---\n").problem != nil)
        #expect(NoteProperties.read("---\na: 1\na: 2\n---\n").problem == "The property “a” appears more than once.")
        #expect(NoteProperties.read("---\ntitulo: [aberto\n---\n").properties.isEmpty)
    }

    @Test func tellsAnEmptyBlockFromNone() {
        #expect(NoteProperties.read("---\n---\n# Nota").hasFrontmatter)
        #expect(NoteProperties.read("---\n# só um comentário\n---\n").properties.isEmpty)
        #expect(!NoteProperties.read("# Nota").hasFrontmatter)
    }

    /// The panel shows the same keys bases read, in the order the note writes them.
    @Test func agreesWithBasesOnTheSampleVault() throws {
        for item in try VaultScanner.scan(sampleVault).allFiles where item.kind == .note {
            let text = try String(contentsOf: item.url, encoding: .utf8)
            let panel = NoteProperties.read(text)
            let base = BaseRecord.properties(in: text).values
            #expect(Set(panel.properties.map(\.key)) == Set(base.keys), "\(item.path)")
            for property in panel.properties {
                #expect(BaseValue(yaml: property.value.yamlEquivalent) == base[property.key], "\(item.path) \(property.key)")
            }
        }
    }
}

private extension BaseValue {
    /// Back to what Yams gives, so `init(yaml:)` can read links and web addresses in it again.
    var yamlEquivalent: Any {
        switch self {
        case .null: NSNull()
        case .bool(let bool): bool
        case .number(let number): number
        case .string(let string): string
        case .date(let date): date
        case .list(let items): items.map(\.yamlEquivalent)
        case .object(let object): object.mapValues(\.yamlEquivalent)
        default: text
        }
    }
}
