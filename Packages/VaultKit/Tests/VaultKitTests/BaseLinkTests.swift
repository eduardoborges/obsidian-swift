import Foundation
import Testing
@testable import VaultKit

/// A small vault in memory: notes with their text, and attachments, which have none.
struct SyntheticVault {
    let records: [BaseRecord]
    let resolver: LinkResolver

    init(_ files: KeyValuePairs<String, String?>) {
        let items = files.map { path, _ in
            let kind: VaultItem.Kind = switch (path as NSString).pathExtension.lowercased() {
            case "md": .note
            case "base": .base
            case "canvas": .canvas
            default: .attachment
            }
            return VaultItem(url: URL(filePath: "/vault/" + path), path: path, kind: kind, children: nil)
        }
        records = zip(items, files).map { item, file in
            BaseRecord(item: item, text: file.value, size: 0, created: nil, modified: nil)
        }
        resolver = LinkResolver(tree: items)
    }

    func query(_ base: String = "") -> BaseQuery {
        BaseQuery(base: try! BaseFile.parse(base), basePath: "Base.base", records: records, resolver: resolver)
    }

    /// Runs `source` for the row of the file at `path`, or for no row when it's `nil`, as a summary does.
    func evaluate(_ source: String, at path: String?, base: String = "") -> BaseValue {
        let query = query(base)
        return RowEvaluation(query: query, record: path.map { path in query.records.first { $0.item.path == path }! })
            .evaluate(source)
    }
}

@Suite struct BaseLinkTests {
    let vault = SyntheticVault([
        "Leituras/Duna.md": "---\nautor: \"[[Frank Herbert#Vida|Herbert]]\"\nserie: \"[[Duna]] e [[Messias]]\"\n---\n",
        "Pessoas/Frank Herbert.md": "",
        "Anexos/capa.png": nil,
        "Casa/Plano.md": "",
        "Trabalho/Plano.md": "",
        "Trabalho/Reunião.md": "",
    ])

    @Test func keepsAPropertyLinksHeadingAndAlias() {
        let autor = vault.evaluate("autor", at: "Leituras/Duna.md")
        #expect(autor == .link(BaseLink(target: "Frank Herbert", subpath: "Vida", display: .text("Herbert"))))
        guard case .link(let link) = autor else { return }
        #expect(link.label == "Herbert")
        // `text` is still the target, which search, grouping and joins read.
        #expect(autor.text == "Frank Herbert")
        #expect(BaseLink(target: "Duna", subpath: "Enredo").label == "Duna › Enredo")
    }

    @Test func readsTextWithSeveralLinksAsText() {
        #expect(vault.evaluate("serie", at: "Leituras/Duna.md") == .string("[[Duna]] e [[Messias]]"))
    }

    /// A cell shows the link as written and writes it back the same way, so editing it can't drop the alias.
    @Test func writesALinkBackWithItsHeadingAndAlias() throws {
        let text = "---\nautor: \"[[Frank Herbert#Vida|Herbert]]\"\n---\n"
        let (properties, inexactKeys) = BaseRecord.properties(in: text)
        let autor = try #require(properties["autor"])
        #expect(inexactKeys.isEmpty)
        #expect(autor.editingText == "[[Frank Herbert#Vida|Herbert]]")
        #expect(autor.survivesEditing(forKey: "autor"))
        #expect(PropertyWriter.setting("autor", to: autor, in: text) == text)
        #expect(PropertyWriter.setting("outro", to: autor, in: text).contains(#"outro: "[[Frank Herbert#Vida|Herbert]]""#))

        // Blanks inside the brackets wouldn't come back.
        #expect(BaseRecord.properties(in: "---\nautor: \"[[ Frank Herbert | Herbert ]]\"\n---\n").inexactKeys == ["autor"])
    }

    @Test func makesLinksFromPathsAndWikilinks() {
        #expect(vault.evaluate(#"link("Duna", "o livro")"#, at: nil) == .link(BaseLink(target: "Duna", display: .text("o livro"))))
        #expect(vault.evaluate(#"link("[[Duna|o livro]]")"#, at: nil) == .link(BaseLink(target: "Duna", display: .text("o livro"))))
        #expect(vault.evaluate(#"link("[[Duna]]", "outro")"#, at: nil) == .link(BaseLink(target: "Duna", display: .text("outro"))))
        #expect(vault.evaluate(#"link("Duna#Enredo")"#, at: nil) == .link(BaseLink(target: "Duna", subpath: "Enredo")))
        #expect(vault.evaluate(#"link(autor, "ele")"#, at: "Leituras/Duna.md")
            == .link(BaseLink(target: "Frank Herbert", subpath: "Vida", display: .text("ele"))))
        #expect(vault.evaluate("link(missing)", at: nil) == .null)
    }

    @Test func keepsAnAttachmentsExtension() {
        #expect(vault.evaluate(#"link(file("Anexos/capa.png"))"#, at: nil) == .link(BaseLink(target: "Anexos/capa.png")))
        #expect(vault.evaluate(#"file.asLink("Capa")"#, at: "Anexos/capa.png") == .link(BaseLink(target: "Anexos/capa.png", display: .text("Capa"))))
        #expect(vault.evaluate("file.asLink()", at: "Leituras/Duna.md") == .link(BaseLink(target: "Leituras/Duna")))
        #expect(vault.evaluate(#"link(file("Anexos/capa.png")).asFile()"#, at: nil) == .file("Anexos/capa.png"))
    }

    @Test func turnsALinkIntoAFile() {
        #expect(vault.evaluate(#"file(link("[[Frank Herbert]]"))"#, at: nil) == .file("Pessoas/Frank Herbert.md"))
        #expect(vault.evaluate(#"file("[[Frank Herbert]]")"#, at: nil) == .file("Pessoas/Frank Herbert.md"))
        #expect(vault.evaluate("file(autor)", at: "Leituras/Duna.md") == .file("Pessoas/Frank Herbert.md"))
        #expect(vault.evaluate(#"file(link("Ninguém"))"#, at: nil) == .null)
    }

    /// A link resolves from the row's note, as a click on it there would: the note in the same folder wins.
    @Test func resolvesFromTheRowsNote() {
        #expect(vault.evaluate(#"link("Plano").asFile()"#, at: "Trabalho/Reunião.md") == .file("Trabalho/Plano.md"))
        #expect(vault.evaluate(#"file("Plano")"#, at: "Trabalho/Reunião.md") == .file("Trabalho/Plano.md"))
        #expect(vault.evaluate(#"link("Plano").asFile()"#, at: nil) == .file("Casa/Plano.md"))
    }
}
