#if DEBUG
import AppKit
import VaultKit

extension EditorDriver {
    static let searchSteps: Set<String> = ["searchresults", "searchopen", "backlinks", "backlinkopen"]

    /// Steps for the sidebar's search and the backlinks inspector. `searchresults=QUERY` prints what the sidebar finds
    /// for QUERY, through the same call: each file under File Names, then under Note Contents, with its lines as
    /// `CARD:LINE "TEXT"` (`-` for the card in a note). `searchopen=QUERY>PATH>N` opens the Nth line found in PATH,
    /// counted from 0, the way a click on it does, then prints the canvas or note that shows and, on a canvas, whether
    /// the selected card is in view. `backlinks` prints the linked mentions of the open file as the inspector finds
    /// them, each source with its mentions as `CARD:LINE TEXT`, and `backlinkopen=PATH>N` opens a source's Nth mention
    /// the way a click on it does, and prints the same as `searchopen`.
    static func driveSearch(_ command: String, _ argument: String) async -> Bool {
        guard let vault else {
            print("drive=error no vault")
            return false
        }
        if command == "backlinks" || command == "backlinkopen" {
            return await driveBacklinks(command, argument, vault: vault)
        }
        let parts = argument.split(separator: ">", omittingEmptySubsequences: false).map(String.init)
        guard let found = try? await vault.index.search(SearchQuery(parsing: parts[0])) else {
            print("drive=error search cancelled")
            return false
        }
        let results = found.rankingLast(vault.config.excludedFiles)
        switch command {
        case "searchresults":
            for (title, section) in [("names", results.nameMatches), ("contents", results.contentMatches)] {
                let files = section.map { result in
                    let lines = result.lines.map { "\($0.card ?? "-"):\($0.line) \"\($0.text)\"" }
                    return "\(result.item.path) (\(result.matchCount)) \(lines.joined(separator: " "))"
                }
                print("drive=search \(title) \(files.isEmpty ? "none" : files.joined(separator: " | "))")
            }
            return true
        case "searchopen":
            guard parts.count == 3, let index = Int(parts[2]),
                  let result = (results.nameMatches + results.contentMatches).first(where: { $0.item.path == parts[1] }),
                  result.lines.indices.contains(index) else {
                print("drive=error no line: \(argument)")
                return false
            }
            vault.reveal(result.item, at: result.lines[index])
            // The canvas opens, then moves the card into view over a quarter of a second.
            try? await Task.sleep(for: .milliseconds(800))
            printShownLocation()
            return true
        default:
            return false
        }
    }

    private static func driveBacklinks(_ command: String, _ argument: String, vault: VaultModel) async -> Bool {
        guard let file = vault.selectedItem else {
            print("drive=error no file")
            return false
        }
        let linked = await vault.index.backlinks(to: file, resolver: vault.resolver).linked
        switch command {
        case "backlinks":
            let groups = linked.map { group in
                let mentions = group.mentions.map { "\($0.card ?? "-"):\($0.line) \($0.text)" }
                return "\(group.source.path) (\(group.mentions.count)) \(mentions.joined(separator: " "))"
            }
            print("drive=backlinks \(file.path) linked=\(groups.isEmpty ? "none" : groups.joined(separator: " | "))")
            return true
        default:
            let parts = argument.split(separator: ">").map(String.init)
            guard parts.count == 2, let index = Int(parts[1]),
                  let group = linked.first(where: { $0.source.path == parts[0] }), group.mentions.indices.contains(index) else {
                print("drive=error no mention: \(argument)")
                return false
            }
            vault.reveal(group.source, at: group.mentions[index])
            try? await Task.sleep(for: .milliseconds(800))
            printShownLocation()
            return true
        }
    }

    /// The file on screen and, for a canvas, its selection and whether the selected cards are all in view.
    static func printShownLocation() {
        guard let viewer = canvas, viewer.item.path == vault?.selection else {
            print("drive=shown \(vault?.selection ?? "none") pending=\(vault?.pendingSelection.map { "line \($0.line)" } ?? "none")")
            return
        }
        let visible = viewer.viewport.visibleRect(in: viewer.size)
        let frames = viewer.selectedNodes.compactMap { viewer.scene?.node(withID: $0)?.frame }
        let inView = !frames.isEmpty && frames.allSatisfy(visible.contains)
        print("drive=shown \(viewer.item.path) selection=\(viewer.selectedNodes.sorted().joined(separator: ",")) in-view=\(inView)")
        printCanvasState()
    }
}
#endif
