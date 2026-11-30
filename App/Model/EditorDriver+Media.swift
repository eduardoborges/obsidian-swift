#if DEBUG
import AppKit
import VaultKit

extension EditorDriver {
    /// Every PDF viewer and media player made since launch, while it lives: the pane's and each embed's.
    static let pdfViewers = NSHashTable<PDFViewerModel>.weakObjects()
    static let mediaPlayers = NSHashTable<MediaPlayerModel>.weakObjects()

    /// Steps for PDFs, videos and audio, in a pane, in reading view or in the editor. Each acts on the first viewer
    /// on screen from the top, or on the Nth with an `N/` prefix, as in `pdf=2/page:3`.
    ///
    /// `pdf=state` prints one `drive=pdf` line per viewer on screen: its file, page, scale, layout, sidebar, Adapt to
    /// Theme, find query and matches, and its height. `pdf=page:N`, `pdf=next`, `pdf=previous`, `pdf=zoomin`,
    /// `pdf=zoomout`, `pdf=fitwidth`, `pdf=fitheight`, `pdf=layout:single|odd|even`,
    /// `pdf=sidebar:thumbnails|outline|off` and `pdf=adapt:on|off` do what the toolbar does. `pdf=find:TEXT`
    /// types into the find bar, `pdf=findopt:case|words|diacritics` toggles an option, `pdf=findnext`,
    /// `pdf=findprevious` and `pdf=findclose` step through the matches and close the bar, `pdf=copylink` copies a
    /// link to the page and prints it, and `pdf=open` opens the PDF in its pane at that page.
    ///
    /// `media=state` prints one `drive=media` line per player on screen: its file, whether it plays a video (with
    /// its size), audio or nothing, and its time. `media=play`, `media=pause` and `media=seek:SECONDS` control it.
    static func driveMedia(_ command: String, _ argument: String) async -> Bool {
        let (index, action) = target(of: argument)
        let (verb, value) = action.split(separator: ":", maxSplits: 1).map(String.init).splitPair
        switch command {
        case "pdf":
            let viewers = shownPDFViewers
            if verb == "state" {
                for viewer in viewers {
                    print("drive=pdf \(describe(viewer))")
                }
                print("drive=pdfs \(viewers.count)")
                return true
            }
            guard viewers.indices.contains(index) else {
                print("drive=error no PDF viewer \(index + 1) of \(viewers.count)")
                return false
            }
            guard await drivePDF(viewers[index], verb, value) else { return false }
            try? await Task.sleep(for: .milliseconds(300))
            print("drive=pdf \(describe(viewers[index]))")
        case "media":
            let players = shownMediaPlayers
            if verb == "state" {
                for player in players {
                    print("drive=media \(describe(player))")
                }
                print("drive=medias \(players.count)")
                return true
            }
            guard players.indices.contains(index) else {
                print("drive=error no media player \(index + 1) of \(players.count)")
                return false
            }
            let player = players[index]
            switch verb {
            case "play": if !player.isPlaying { player.togglePlayback() }
            case "pause": player.pause()
            case "seek": player.seek(to: Double(value) ?? 0)
            default:
                print("drive=error unknown media step: \(action)")
                return false
            }
            try? await Task.sleep(for: .milliseconds(500))
            print("drive=media \(describe(player))")
        default:
            return false
        }
        return true
    }

    private static func drivePDF(_ viewer: PDFViewerModel, _ verb: String, _ value: String) async -> Bool {
        switch verb {
        case "page": viewer.goToPage(Int(value) ?? 1)
        case "next": viewer.goToNextPage()
        case "previous": viewer.goToPreviousPage()
        case "zoomin": viewer.zoomIn()
        case "zoomout": viewer.zoomOut()
        case "fitwidth": viewer.fitWidth()
        case "fitheight": viewer.fitHeight()
        case "layout":
            let layouts: [String: PDFPageLayout] = ["single": .single, "odd": .oddPagesLeft, "even": .evenPagesLeft]
            guard let layout = layouts[value] else {
                print("drive=error unknown layout: \(value)")
                return false
            }
            viewer.layout = layout
        case "sidebar":
            switch value {
            case "thumbnails": viewer.sidebarContent = .thumbnails
            case "outline": viewer.sidebarContent = .outline
            default: break
            }
            viewer.showsSidebar = value != "off"
        case "adapt": viewer.adaptsToTheme = value == "on"
        case "find":
            viewer.showFind()
            viewer.findText = value
            // The search waits for typing to pause, then reads the pages.
            try? await Task.sleep(for: .milliseconds(600))
        case "findopt":
            switch value {
            case "case": viewer.findOptions.matchesCase.toggle()
            case "words": viewer.findOptions.matchesWholeWords.toggle()
            case "diacritics": viewer.findOptions.matchesDiacritics.toggle()
            default:
                print("drive=error unknown find option: \(value)")
                return false
            }
            try? await Task.sleep(for: .milliseconds(400))
        case "findnext": viewer.showMatch(forward: true)
        case "findprevious": viewer.showMatch(forward: false)
        case "findclose": viewer.closeFind()
        case "copylink":
            viewer.copyLinkToPage()
            print("drive=copied \(NSPasteboard.general.string(forType: .string) ?? "nothing")")
        case "open": viewer.openInPane()
        default:
            print("drive=error unknown pdf step: \(verb)")
            return false
        }
        return true
    }

    /// `2/page:3` is the second viewer, page 3. Without a prefix, the first.
    private static func target(of argument: String) -> (index: Int, action: String) {
        let parts = argument.split(separator: "/", maxSplits: 1).map(String.init)
        if parts.count == 2, let number = Int(parts[0]), number > 0 {
            return (number - 1, parts[1])
        }
        return (0, argument)
    }

    /// Viewers whose PDFKit view is in a window, from the top of the window down.
    private static var shownPDFViewers: [PDFViewerModel] {
        pdfViewers.allObjects
            .filter { $0.view?.window != nil }
            .sorted { windowY(of: $0.view) > windowY(of: $1.view) }
    }

    /// Players that have read their file and are still around, by the file's path.
    private static var shownMediaPlayers: [MediaPlayerModel] {
        mediaPlayers.allObjects
            .filter { $0.playback != .loading }
            .sorted { $0.file.path < $1.file.path }
    }

    private static func windowY(of view: NSView?) -> CGFloat {
        guard let view else { return 0 }
        return view.convert(view.bounds, to: nil).maxY
    }

    private static func describe(_ viewer: PDFViewerModel) -> String {
        let view = viewer.view
        let sidebar = viewer.showsSidebar ? "\(viewer.sidebarContent)" : "off"
        let scale = view.map { String(format: "%.2f", $0.scaleFactor) } ?? "-"
        let find = viewer.isFinding ? " find=\"\(viewer.findText)\" \(viewer.findStatus)" : ""
        return "\(viewer.file.path) \(viewer.state) page \(viewer.pageNumber) of \(viewer.pageCount) scale \(scale)"
            + " layout \(viewer.layout.rawValue) sidebar \(sidebar) adapt \(viewer.adaptsToTheme ? "on" : "off")"
            + " filters \(view?.contentFilters.count ?? 0) height \(Int(view?.bounds.height ?? 0))\(find)"
    }

    private static func describe(_ player: MediaPlayerModel) -> String {
        let playback = switch player.playback {
        case .loading: "loading"
        case .video(let size): "video \(Int(size.width))x\(Int(size.height))"
        case .audio: "audio"
        case .unplayable: "unplayable"
        }
        return "\(player.file.path) \(playback) \(player.isPlaying ? "playing" : "paused")"
            + " \(String(format: "%.1f", player.currentTime))/\(String(format: "%.1f", player.duration))s"
    }
}

private extension Array where Element == String {
    /// `["page", "3"]` as `("page", "3")`, and `["next"]` as `("next", "")`.
    var splitPair: (String, String) {
        (first ?? "", count > 1 ? self[1] : "")
    }
}
#endif
