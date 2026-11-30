import Foundation
import Testing
@testable import VaultKit

@Suite struct ObsidianURITests {
    private func parse(_ text: String) throws -> ObsidianURI {
        try ObsidianURI(parsing: text)
    }

    // MARK: Actions

    @Test func readsOpen() throws {
        let uri = try parse("obsidian://open?vault=my%20vault&file=my%20note")
        #expect(uri.scheme == "obsidian")
        #expect(uri.vault == "my vault")
        #expect(uri.action == .open(.file("my note")))

        #expect(try parse("obsidian://open?vault=my%20vault").action == .open(.vault))
        #expect(try parse("obsidian://open").action == .open(.vault))
        #expect(try parse("obsidian://open?vault=ef6ca3e3b524d22f").vault == "ef6ca3e3b524d22f")
        // `path` wins over `file`, and `paneType` changes nothing here.
        let path = try parse("obsidian://open?path=%2Fhome%2Fuser%2Fmy%20vault%2Fnote&file=other&paneType=tab")
        #expect(path.action == .open(.path("/home/user/my vault/note")))
    }

    @Test func keepsTheHeadingOrBlockInTheFile() throws {
        #expect(try parse("obsidian://open?file=Note%23Plan").action == .open(.file("Note#Plan")))
        #expect(try parse("obsidian://open?file=Note%23%5Esummary").action == .open(.file("Note#^summary")))
        // Left unencoded, the `#` would start the URL's fragment. It stays with the file instead.
        #expect(try parse("obsidian://open?vault=v&file=Note#Plan").action == .open(.file("Note#Plan")))
    }

    @Test func readsNew() throws {
        let uri = try parse("obsidian://new?vault=my%20vault&name=my%20note&content=Buy%20milk&silent=true")
        guard case .new(let request) = uri.action else {
            Issue.record("Not new: \(uri.action)")
            return
        }
        #expect(request.target == .name("my note"))
        #expect(request.content == "Buy milk")
        #expect(request.isSilent)
        #expect(request.placement == .create)
        #expect(request.spacing == nil)
        #expect(!request.usesClipboard)
    }

    @Test func picksTheNoteTargetInOrder() throws {
        func target(_ query: String) throws -> ObsidianURI.NoteTarget? {
            guard case .new(let request) = try parse("obsidian://new?" + query).action else { return nil }
            return request.target
        }
        #expect(try target("") == .untitled)
        #expect(try target("name=a") == .name("a"))
        #expect(try target("name=a&file=path%2Fto%2Fb") == .file("path/to/b"))
        #expect(try target("name=a&file=b&path=%2Fvault%2Fc") == .path("/vault/c"))
    }

    @Test func readsPlacementAndSpacing() throws {
        func request(_ query: String) throws -> ObsidianURI.NoteRequest? {
            guard case .new(let request) = try parse("obsidian://new?file=n&" + query).action else { return nil }
            return request
        }
        #expect(try request("append=true")?.placement == .append)
        #expect(try request("append")?.placement == .append)
        #expect(try request("prepend=1")?.placement == .prepend)
        #expect(try request("overwrite=true")?.placement == .overwrite)
        // Overwrite only counts without append or prepend.
        #expect(try request("overwrite=true&append=true")?.placement == .append)
        // Prepend wins over append, as in Obsidian.
        #expect(try request("append=true&prepend=true")?.placement == .prepend)
        // Since Obsidian 1.15.1 a heading alone appends to it.
        #expect(try request("heading=Tasks")?.placement == .append)
        #expect(try request("heading=Tasks&prepend=true")?.heading == "Tasks")
        #expect(try request("append=false")?.placement == .create)
        #expect(try request("append=true&spacing=newline")?.spacing == .newline)
        #expect(try request("append=true&spacing=INLINE")?.spacing == .inline)
        #expect(try request("append=true&spacing=other")?.spacing == .auto)
        #expect(try request("clipboard")?.usesClipboard == true)
        #expect(try request("silent=false")?.isSilent == false)
    }

    @Test func readsTheOtherActions() throws {
        guard case .daily(let daily) = try parse("obsidian://daily?vault=my%20vault&append=true&heading=Log&content=Called%20Sam").action else {
            Issue.record("Not daily")
            return
        }
        #expect(daily.heading == "Log")
        #expect(daily.content == "Called Sam")
        #expect(daily.placement == .append)

        guard case .unique(let unique) = try parse("obsidian://unique?vault=my%20vault&content=Hello%20World").action else {
            Issue.record("Not unique")
            return
        }
        #expect(unique.content == "Hello World")

        #expect(try parse("obsidian://search?vault=my%20vault&query=Obsidian").action == .search(query: "Obsidian"))
        #expect(try parse("obsidian://search?vault=my%20vault").action == .search(query: nil))
        #expect(try parse("obsidian://choose-vault").action == .chooseVault)
        #expect(try parse("obsidian://hook-get-address").action == .hookGetAddress)
        // Case and a trailing slash in the action don't count.
        #expect(try parse("obsidian://Open/?file=a").action == .open(.file("a")))
    }

    @Test func readsTheShorthands() throws {
        let note = try parse("obsidian://vault/my vault/my note")
        #expect(note.vault == "my vault")
        #expect(note.action == .open(.file("my note")))

        let nested = try parse("obsidian://vault/my%20vault/Pasta/Sub/Nota%23Plan")
        #expect(nested.vault == "my vault")
        #expect(nested.action == .open(.file("Pasta/Sub/Nota#Plan")))

        #expect(try parse("obsidian://vault/my%20vault").action == .open(.vault))
        #expect(try parse("obsidian://vault/my%20vault/").action == .open(.vault))
        // An encoded slash stays in the vault's name.
        #expect(try parse("obsidian://vault/a%2Fb/n").vault == "a/b")

        #expect(try parse("obsidian:///absolute/path/to/my note").action == .open(.path("/absolute/path/to/my note")))
        #expect(try parse("obsidian:///Users/me/Notas/Caf%C3%A9.md").action == .open(.path("/Users/me/Notas/Café.md")))
    }

    @Test func decodesLikeJavaScript() throws {
        // `+` stays a plus, as `decodeURIComponent` leaves it, and a broken escape stays as written.
        #expect(try parse("obsidian://open?file=C%2B%2B+notes").action == .open(.file("C+++notes")))
        #expect(try parse("obsidian://open?file=100%").action == .open(.file("100%")))
        #expect(try parse("obsidian://open?file=%F0%9F%92%BC%20Trabalho%2FAta").action == .open(.file("💼 Trabalho/Ata")))
        #expect(try parse("obsidian://open?file=Caf%C3%A9").action == .open(.file("Café")))
        // A parameter given twice keeps its last value.
        #expect(try parse("obsidian://open?file=a&file=b").action == .open(.file("b")))
    }

    @Test func readsCallbacks() throws {
        let uri = try parse("obsidian://new?name=a&x-success=myapp%3A%2F%2Fx-callback-url%2Fdone&x-error=myapp://failed")
        #expect(uri.successCallback == "myapp://x-callback-url/done")
        #expect(uri.errorCallback == "myapp://failed")
    }

    @Test func readsTheAppsOwnScheme() throws {
        let uri = try parse("obsidian-swift://open?vault=Notas&file=Treino")
        #expect(uri.scheme == "obsidian-swift")
        #expect(uri.action == .open(.file("Treino")))
        #expect(try parse("OBSIDIAN://open").scheme == "obsidian")
    }

    @Test func refusesOtherLinks() {
        #expect(throws: ObsidianURI.ParseError.unknownScheme("https")) { try parse("https://obsidian.md") }
        #expect(throws: ObsidianURI.ParseError.notAURI) { try parse("obsidian:open") }
        #expect(throws: ObsidianURI.ParseError.notAURI) { try parse("Nota") }
        #expect(throws: ObsidianURI.ParseError.unknownAction("frobnicate")) { try parse("obsidian://frobnicate?x=1") }
    }

    // MARK: Writing links

    @Test func writesTheOpenURLObsidianCopies() {
        #expect(ObsidianURI.openURL(vault: "my vault", path: "path/to/my note.md")
            == "obsidian://open?vault=my%20vault&file=path%2Fto%2Fmy%20note")
        #expect(ObsidianURI.openURL(vault: "Notas", path: "Anexos/foto.png") == "obsidian://open?vault=Notas&file=Anexos%2Ffoto.png")
        #expect(ObsidianURI.openURL(vault: "Notas", path: "C++ & #1.md") == "obsidian://open?vault=Notas&file=C%2B%2B%20%26%20%231")
        #expect(ObsidianURI.openURL(vault: "Notas", path: "💼 Trabalho/Ata.md", scheme: "obsidian-swift")
            == "obsidian-swift://open?vault=Notas&file=%F0%9F%92%BC%20Trabalho%2FAta")
    }

    @Test func openURLsReadBackToTheSameFile() throws {
        let url = ObsidianURI.openURL(vault: "Cofre (1)", path: "Pasta/Nota #2 & 100%.md")
        let uri = try parse(url)
        #expect(uri.vault == "Cofre (1)")
        #expect(uri.action == .open(.file("Pasta/Nota #2 & 100%")))
    }

    @Test func writesCallbacks() {
        let url = ObsidianURI.callbackURL("myapp://x-callback-url/done", adding: ["name": "Nota", "url": "obsidian://open?vault=a&file=b"])
        #expect(url?.absoluteString == "myapp://x-callback-url/done?name=Nota&url=obsidian%3A%2F%2Fopen%3Fvault%3Da%26file%3Db")
        #expect(ObsidianURI.callbackURL("myapp://done?id=1", adding: ["name": "a b"])?.absoluteString == "myapp://done?id=1&name=a%20b")
        #expect(ObsidianURI.callbackURL("not a url", adding: ["name": "a"]) == nil)
        #expect(ObsidianURI.callbackURL("file:///Applications/Calculator.app", adding: ["name": "a"]) == nil)
        #expect(ObsidianURI.callbackURL("obsidian://new?name=loop", adding: ["name": "a"]) == nil)
    }

    @Test func writesMarkdownLinks() {
        #expect(ObsidianURI.markdownLink(name: "Nota", url: "obsidian://open?vault=a&file=Nota") == "[Nota](obsidian://open?vault=a&file=Nota)")
        #expect(ObsidianURI.markdownLink(name: "[x]", url: "u") == "[\\[x\\]](u)")
    }

    @Test func answersHookGetAddressAsObsidianDoes() throws {
        let uri = try ObsidianURI(parsing: "obsidian://hook-get-address?x-error=hook%3A%2F%2Ferror")
        let file = (name: "Nota", path: "Pasta/Nota.md")
        // Obsidian answers only when the user allows URI callbacks.
        #expect(uri.addressReply(vault: "Notas", openFile: file, allowsCallbacks: false) == .nothing)
        #expect(uri.addressReply(vault: "Notas", openFile: nil, allowsCallbacks: false) == .nothing)
        #expect(uri.addressReply(vault: "Notas", openFile: file, allowsCallbacks: true)
            == .copy("[Nota](obsidian://open?vault=Notas&file=Pasta%2FNota)"))
        let notFound = try #require(URL(string: "hook://error?errorCode=NotFound&errorMessage=No%20file%20is%20open%20at%20the%20moment"))
        #expect(uri.addressReply(vault: "Notas", openFile: nil, allowsCallbacks: true) == .error(notFound))

        let success = try ObsidianURI(parsing: "obsidian://hook-get-address?x-success=hook%3A%2F%2Fok")
        #expect(success.addressReply(vault: "Notas", openFile: file, allowsCallbacks: true) == .success)
        #expect(success.addressReply(vault: "Notas", openFile: nil, allowsCallbacks: true) == .nothing)
    }

    // MARK: Routing

    @Test func forwardsObsidianLinksUntilTheUserOptsIn() {
        #expect(ObsidianURI.route(scheme: "obsidian", isDefaultForObsidianLinks: false, isObsidianInstalled: true) == .forward)
        #expect(ObsidianURI.route(scheme: "obsidian", isDefaultForObsidianLinks: true, isObsidianInstalled: true) == .handle)
        #expect(ObsidianURI.route(scheme: "obsidian", isDefaultForObsidianLinks: false, isObsidianInstalled: false) == .handle)
        #expect(ObsidianURI.route(scheme: "obsidian-swift", isDefaultForObsidianLinks: false, isObsidianInstalled: true) == .handle)
    }

    @Test func dropsTheChoiceOnceObsidianTakesItsLinksBack() {
        let app = "dev.obsidianswift.app"
        #expect(ObsidianURI.choiceHolds(optedIn: true, handler: app, thisApp: app))
        // Obsidian.app makes itself the handler again when it starts.
        #expect(!ObsidianURI.choiceHolds(optedIn: true, handler: "md.obsidian", thisApp: app))
        #expect(!ObsidianURI.choiceHolds(optedIn: true, handler: nil, thisApp: app))
        // Launch Services picking this app isn't the user's choice.
        #expect(!ObsidianURI.choiceHolds(optedIn: false, handler: app, thisApp: app))
    }
}
