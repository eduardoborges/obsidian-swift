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

    /// `basePath` is the file `this` stands for.
    func query(_ base: String = "", basePath: String = "Base.base") -> BaseQuery {
        BaseQuery(base: try! BaseFile.parse(base), basePath: basePath, records: records, resolver: resolver)
    }

    /// Runs `source` for the row of the file at `path`, or for no row when it's `nil`, as a summary does.
    func evaluate(_ source: String, at path: String?, base: String = "", this: String = "Base.base") -> BaseValue {
        let query = query(base, basePath: this)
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
        // `text` is the target, which search, grouping and joins read.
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

    /// A property a template left empty points nowhere. Only `[[#Heading]]` points to the note it's in.
    @Test func readsBlankTextAsNoFile() {
        let template = SyntheticVault([
            "Notas/A.md": "---\nvazio: \"\"\nbranco: \"  \"\nsecao: \"[[#Enredo]]\"\n---\n",
            "Notas/B.md": "",
        ])
        let note = "Notas/A.md"
        for source in ["file('')", "file(vazio)", "file(branco)", "image(vazio)", "image(branco)", "link(vazio)", "link(branco)"] {
            #expect(template.evaluate(source, at: note) == .null, "\(source)")
        }
        #expect(template.evaluate("link(vazio) == file", at: note) == .bool(false))
        #expect(template.evaluate("[link(vazio)].contains(file)", at: note) == .bool(false))
        #expect(template.evaluate("file(vazio).hasTag('x')", at: note) == .null)
        #expect(template.evaluate("file.hasLink('')", at: note) == .bool(false))
        #expect(template.evaluate("file.hasLink(vazio)", at: note) == .bool(false))

        #expect(template.evaluate("file(secao)", at: note) == .file(note))
        #expect(template.evaluate("secao == file", at: note) == .bool(true))
        #expect(template.evaluate("link('#Enredo').asFile()", at: note) == .file(note))
    }

    // MARK: Equality

    let places = SyntheticVault([
        "Lugares.md": "",
        "Lugares/Café Girondino.md": "---\ntipo: [\"[[Lugares]]\", \"[[Cafés|café]]\"]\nperto: \"[[Lugares/Praça]]\"\n---\n",
        "Lugares/Praça.md": "---\ntipo: \"[[Lugares.md]]\"\n---\n",
        "Lugares/Museu.md": "---\ntipo: \"[[Outros]]\"\n---\n",
        "Base.base": nil,
    ])

    /// Two links are equal when they point to the same file, or, when neither points anywhere, when they're
    /// written the same.
    @Test func comparesLinksByTheirFile() {
        let cafe = "Lugares/Café Girondino.md"
        #expect(places.evaluate(#"link("Praça") == link("Lugares/Praça")"#, at: cafe) == .bool(true))
        #expect(places.evaluate(#"perto == link("[[Praça|a praça]]")"#, at: cafe) == .bool(true))
        #expect(places.evaluate(#"link("Praça") != link("Lugares")"#, at: cafe) == .bool(true))
        #expect(places.evaluate(#"link("Cafés") == link("Cafés")"#, at: cafe) == .bool(true))
        #expect(places.evaluate(#"link("Cafés") == link("Cafés#Menu")"#, at: cafe) == .bool(false))
        // One that points to a file and one that doesn't never match, even with the same name.
        #expect(places.evaluate(#"link("Praça") == link("Lugares/Praça/")"#, at: cafe) == .bool(false))
        // Text compares with the target.
        #expect(places.evaluate(#"perto == "Lugares/Praça""#, at: cafe) == .bool(true))
    }

    /// `unique()` keeps one of the links that `==` finds equal.
    @Test func keepsOneLinkPerFileInUnique() {
        let cafe = "Lugares/Café Girondino.md"
        #expect(places.evaluate(#"[perto, link("Praça", "a praça"), link("Lugares")].unique().length"#, at: cafe) == .number(2))
        #expect(places.evaluate(#"[link("Cafés"), link("Cafés|café"), "a", "a"].unique().length"#, at: cafe) == .number(2))
        // The first of the equal items stays, in its place.
        #expect(places.evaluate(#"[link("Lugares"), perto, file("Lugares/Praça.md"), file("Lugares.md")].unique()"#, at: cafe)
            == .list([.link(BaseLink(target: "Lugares")), .link(BaseLink(target: "Lugares/Praça"))]))
        #expect(places.evaluate(#"[link("Cafés"), "Cafés", 1, link("Praça"), file("Lugares/Praça.md")].unique().length"#, at: cafe) == .number(3))
    }

    @Test func makesALinkOrAFileFromThis() {
        #expect(places.evaluate("link(this)", at: nil, this: "Lugares.md") == .link(BaseLink(target: "Lugares")))
        #expect(places.evaluate(#"link(this, "aqui")"#, at: nil, this: "Lugares.md") == .link(BaseLink(target: "Lugares", display: .text("aqui"))))
        #expect(places.evaluate("file(this)", at: nil, this: "Lugares.md") == .file("Lugares.md"))
    }

    @Test func comparesALinkWithAFileOrThis() {
        let cafe = "Lugares/Café Girondino.md"
        #expect(places.evaluate(#"perto == file("Lugares/Praça.md")"#, at: cafe) == .bool(true))
        #expect(places.evaluate(#"file("Lugares/Praça.md") == perto"#, at: cafe) == .bool(true))
        #expect(places.evaluate(#"perto == file("Lugares/Museu.md")"#, at: cafe) == .bool(false))
        #expect(places.evaluate("perto == this", at: cafe, this: "Lugares/Praça.md") == .bool(true))
        #expect(places.evaluate("perto != this", at: cafe) == .bool(true))
        #expect(places.evaluate("file == this", at: cafe, this: cafe) == .bool(true))
        #expect(places.evaluate("this == file", at: cafe, this: "Lugares.md") == .bool(false))
    }

    /// The official Places base lists the notes whose `type` holds a link to the note it's embedded in.
    @Test func findsThisInAListOfLinks() {
        let notes = ["Lugares/Café Girondino.md", "Lugares/Praça.md", "Lugares/Museu.md"]
        let found = notes.filter { places.evaluate("list(tipo).contains(this)", at: $0, this: "Lugares.md") == .bool(true) }
        #expect(found == ["Lugares/Café Girondino.md", "Lugares/Praça.md"])
        #expect(places.evaluate(#"tipo.containsAll(this, link("Cafés"))"#, at: notes[0], this: "Lugares.md") == .bool(true))
        #expect(places.evaluate(#"tipo.containsAny(file("Lugares/Museu.md"), this)"#, at: notes[0], this: "Lugares.md") == .bool(true))
        #expect(places.evaluate(#"[perto].contains(file("Lugares/Praça.md"))"#, at: notes[0]) == .bool(true))
    }
}
