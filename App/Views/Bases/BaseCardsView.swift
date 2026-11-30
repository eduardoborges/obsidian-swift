import AppKit
import SwiftUI
import VaultKit

/// A cards view, as in Obsidian: a grid of cards, each as wide as the view's `cardSize` or wider to fill its row,
/// split into the view's groups. A card shows the cover the view's `image` names, then the first property as its
/// title and the others under it.
struct BaseCardsView: View {
    let table: BaseTable
    let document: BaseDocument
    let vault: VaultModel

    var body: some View {
        let content = VStack(alignment: .leading, spacing: 8) {
            if let groups = table.filledGroups {
                ForEach(groups) { group in
                    let isCollapsed = document.foldedGroups.contains(group.id)
                    GroupHeader(group: group, isCollapsed: isCollapsed, vault: vault) {
                        if isCollapsed { document.foldedGroups.remove(group.id) } else { document.foldedGroups.insert(group.id) }
                    }
                    if !isCollapsed {
                        grid(group.rows)
                    }
                }
            } else {
                grid(table.rows)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, document.isEmbedded ? 12 : 16)
        // An embed grows with its cards, and the note around it scrolls.
        if document.isEmbedded {
            content
        } else {
            ScrollView { content }
        }
    }

    private func grid(_ rows: [BaseTable.Row]) -> some View {
        let layout = document.currentView?.layout ?? .init()
        return LazyVGrid(
            columns: [GridItem(.adaptive(minimum: layout.cardWidth), spacing: 12, alignment: .top)],
            alignment: .leading, spacing: 12
        ) {
            ForEach(rows) { row in
                BaseCardView(row: row, table: table, layout: layout, coverRatio: layout.coverAspectRatio(forType: "cards"), document: document, vault: vault)
            }
        }
    }
}

/// A card in a cards view or on a kanban board: the cover, when the view names an `image`, the first property as the
/// title and the others under it, each with its name. A click, or Return once it has the keyboard, opens the note.
/// Links and tags inside it keep their own clicks.
struct BaseCardView: View {
    let row: BaseTable.Row
    let table: BaseTable
    let layout: BaseFile.View.Layout
    /// The cover's height over its width.
    let coverRatio: Double
    let document: BaseDocument
    let vault: VaultModel
    @State private var isHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if layout.image != nil {
                BaseCoverView(cover: cover, fitsInside: layout.imageFitsInside, ratio: coverRatio)
            }
            VStack(alignment: .leading, spacing: 6) {
                BaseRowValue(row: row, index: 0, table: table, document: document, vault: vault)
                    .fontWeight(.semibold)
                    .lineLimit(2)
                ForEach(shownProperties, id: \.self) { index in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(table.columns[index].title)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        BaseRowValue(row: row, index: index, table: table, document: document, vault: vault)
                            .lineLimit(1)
                    }
                }
            }
            .padding(10)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(.rect(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(isHovered ? Color.accentColor.opacity(0.6) : Color(nsColor: .separatorColor)))
        .contentShape(.rect(cornerRadius: 8))
        .onHover { isHovered = $0 }
        .onTapGesture { open() }
        .focusable()
        .onKeyPress(.return) {
            open()
            return .handled
        }
        .help("Open \(row.item.name)")
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Opens the note")
        .accessibilityAction { open() }
    }

    /// The properties under the title: the view's other columns that have a value.
    private var shownProperties: [Int] {
        row.cells.indices.dropFirst().filter { !row.cells[$0].isEmpty }
    }

    private var cover: BaseCover? {
        row.image.flatMap { BaseCover.cover(for: $0, from: row.item.path, resolver: vault.resolver) }
    }

    private func open() {
        vault.reveal(row.item)
    }
}

/// One of a row's values, as a card or a list draws it. The name column shows the file's name, as the table does.
struct BaseRowValue: View {
    let row: BaseTable.Row
    let index: Int
    let table: BaseTable
    let document: BaseDocument
    let vault: VaultModel

    var body: some View {
        if !table.columns.indices.contains(index) || !row.cells.indices.contains(index) {
            Text(row.item.name)
        } else if table.columns[index].key == "file.name" {
            Text(row.item.name)
        } else {
            let key = table.columns[index].key
            BaseValueView(value: row.cells[index], vault: vault, source: row.item.path, isTags: key == "file.tags" || document.columnTypes[key] == .tags)
        }
    }
}

/// The top of a card: an image from the vault or the web, filling the cover or shown whole inside it, or a plain
/// color. A card whose image can't be found or loaded shows an empty cover, as in Obsidian.
struct BaseCoverView: View {
    let cover: BaseCover?
    let fitsInside: Bool
    /// The cover's height over its width.
    let ratio: Double
    @State private var image: NSImage?

    var body: some View {
        Rectangle()
            .fill(fill)
            .aspectRatio(CGFloat(1 / ratio), contentMode: .fit)
            .frame(maxWidth: .infinity)
            .overlay {
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: fitsInside ? .fit : .fill)
                }
            }
            .clipped()
            .accessibilityHidden(true)
            .task(id: cover) {
                image = nil
                guard let location else { return }
                image = await EmbedImageLoader.shared.image(at: location)?.image
            }
    }

    private var fill: AnyShapeStyle {
        if case .color(let hex) = cover, let rgb = HTMLLabel.rgb(hex) {
            return AnyShapeStyle(Color(red: rgb.red, green: rgb.green, blue: rgb.blue))
        }
        return AnyShapeStyle(.quaternary)
    }

    private var location: ImageLocation? {
        switch cover {
        case .file(let item): .file(item.url)
        case .web(let url): .web(url)
        case .color, nil: nil
        }
    }
}
