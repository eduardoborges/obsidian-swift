import SwiftUI
import VaultKit

/// The files the note in reading view or the editor embeds, for File › Embedded Files: one entry per file, or per
/// heading or block of a note, since each opens the note at its own place. Their context menus need a home in the
/// menu bar, and this also reaches images inside a line of text, which take no click.
struct EmbeddedFiles: Equatable {
    struct Item: Identifiable {
        enum Target {
            case file(EmbedRequest)
            case web(URL)
        }

        let id: String
        let title: String
        let target: Target
    }

    let items: [Item]

    init(blocks: [Block], context: BlockContext) {
        self.init(embeds: ReadingModel.embeds(in: blocks), context: context)
    }

    /// The editor lists the embeds it shows, in the order of the note.
    init(embeds: [Embed], context: BlockContext) {
        var seen: Set<String> = []
        items = embeds.compactMap { embed in
            let item: Item
            if let url = embed.remoteURL {
                // A `data:` image is in the note itself, so there's nothing to open.
                guard !url.isDataURI else { return nil }
                item = Item(id: url.absoluteString, title: Self.title(for: url), target: .web(url))
            } else if let file = context.file(for: embed) {
                let request = EmbedRequest(embed: embed, file: file, context: context)
                let id = request.notePart.map { "\(file.path)#\($0)" } ?? file.path
                item = Item(id: id, title: request.title, target: .file(request))
            } else {
                return nil
            }
            return seen.insert(item.id).inserted ? item : nil
        }
    }

    /// `foto.png (example.com)`.
    private static func title(for url: URL) -> String {
        guard let host = url.host() else { return url.absoluteString }
        let name = url.lastPathComponent
        return name.isEmpty || name == "/" ? host : "\(name) (\(host))"
    }

    // The menu bar is rebuilt only when the list of files changes.
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.items.map(\.id) == rhs.items.map(\.id)
    }
}

/// The embed whose widget is selected in the editor, for Edit › Edit Embed Link.
struct SelectedEmbed: Equatable {
    /// The editor's widget host, since each editor counts its widgets from one.
    let host: ObjectIdentifier
    let widgetID: Int
    /// The Edit menu's name for `editLink`. A ```base block the editor draws has code to edit, not a link.
    var editTitle = "Edit Embed Link"
    /// Puts the caret in the embed's Markdown, as Return does.
    let editLink: () -> Void
    /// The cell being edited, when the widget is a table.
    var table: TableCellSelection? = nil
    /// Starts editing a table's cells in its grid, for Format › Table › Edit Cell: a table widget that's selected,
    /// or one whose Markdown the caret is in.
    var editCell: (() -> Void)? = nil
    /// False while the caret is in a table's Markdown, which needs no Edit Table Markdown.
    var isWidgetSelected = true

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.host == rhs.host && lhs.widgetID == rhs.widgetID && lhs.table == rhs.table
            && (lhs.editCell == nil) == (rhs.editCell == nil) && lhs.isWidgetSelected == rhs.isWidgetSelected
    }
}

extension FocusedValues {
    /// Set while reading view or the editor shows a note.
    @Entry var embeddedFiles: EmbeddedFiles?
    /// Set while an embed's widget is selected in the editor.
    @Entry var selectedEmbed: SelectedEmbed?
}

/// File › Embedded Files: the actions of each embed's context menu. Edit › Edit Embed Link: Return on a selected
/// embed in the editor.
struct EmbedCommands: Commands {
    @FocusedValue(\.embeddedFiles) private var embeddedFiles
    @FocusedValue(\.selectedEmbed) private var selectedEmbed

    var body: some Commands {
        CommandGroup(after: .pasteboard) {
            Button(selectedEmbed?.editTitle ?? "Edit Embed Link") { selectedEmbed?.editLink() }
                .disabled(selectedEmbed?.isWidgetSelected != true)
        }
        CommandGroup(after: .newItem) {
            let items = embeddedFiles?.items ?? []
            Menu("Embedded Files") {
                ForEach(items) { item in
                    Menu(item.title) {
                        switch item.target {
                        case .file(let request):
                            EmbedFileMenu(request: request)
                        case .web(let url):
                            Button("Open in Browser") { NSWorkspace.shared.open(url) }
                        }
                    }
                }
            }
            .disabled(items.isEmpty)
        }
    }
}
