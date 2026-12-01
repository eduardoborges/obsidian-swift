import AppKit
import SwiftUI
import VaultKit

/// The items of a list, one after another, each drawn as its own value: a link or a tag as a pill, text as a
/// plain chip.
struct BaseListValue: View {
    let items: [BaseValue]
    let vault: VaultModel
    let source: String?
    let isTags: Bool

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                itemView(item)
                    // Each item keeps its text, and the ones that don't fit are cut off. Shrinking them all would
                    // leave a row of ellipses. A single item shortens instead.
                    .fixedSize(horizontal: items.count > 1, vertical: false)
            }
        }
        .frame(minWidth: 0, alignment: .leading)
        .clipped()
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func itemView(_ item: BaseValue) -> some View {
        switch item {
        case .string(let text) where isTags:
            BaseTagPill(tag: text, vault: vault)
        case .string(let text):
            Text(text)
                .lineLimit(1)
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
                .background(.quaternary, in: .capsule)
        case .null:
            EmptyView()
        default:
            BaseValueView(value: item, vault: vault, source: source)
        }
    }
}

/// A link to a note or file, labeled with its alias or display text. A click opens it, resolved from the note the
/// row stands for, as a click on the link in that note would.
struct BaseLinkPill: View {
    let link: BaseLink
    let vault: VaultModel
    let source: String?

    var body: some View {
        let file = vault.file(for: link, from: source)
        // Obsidian dims a link to a missing note. Gray text keeps it readable, where a faded accent wouldn't.
        let tint = file == nil ? Color.secondary : Color.accentColor
        Button {
            if let file {
                vault.open(file, at: link.wikiLink.subpath)
            } else {
                vault.follow(link.wikiLink)
            }
        } label: {
            label
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
                .background(tint.opacity(0.12), in: .capsule)
                .foregroundStyle(tint)
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .help(file.map { "Open “\($0.name)”" } ?? "“\(link.target)” isn't in the vault")
        .accessibilityLabel(file == nil ? "Link to \(link.label), not in the vault" : "Link to \(link.label)")
    }

    @ViewBuilder private var label: some View {
        if case .icon(let name) = link.display {
            BaseIconValue(name: name)
        } else {
            Text(link.label)
        }
    }
}

/// A file a formula gives, like each of `file.backlinks`, by its name. A click opens it.
struct BaseFilePill: View {
    let path: String
    let vault: VaultModel

    var body: some View {
        let file = vault.tree.item(atPath: path)
        let name = file?.name ?? ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        Button {
            if let file { vault.open(file, at: nil) }
        } label: {
            Text(name)
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
                .background(Color.accentColor.opacity(0.12), in: .capsule)
                .foregroundStyle(Color.accentColor)
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .disabled(file == nil)
        .help("Open “\(name)”")
        .accessibilityLabel("Link to \(name)")
    }
}

/// A tag, written with its `#`. A click searches the vault for it, as in Obsidian.
struct BaseTagPill: View {
    let tag: String
    let vault: VaultModel

    var body: some View {
        let title = tag.hasPrefix("#") ? tag : "#" + tag
        Button {
            vault.searchRequest = "tag:" + title
        } label: {
            Text(title)
                .lineLimit(1)
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
                .background(.purple.opacity(0.12), in: .capsule)
                .foregroundStyle(.purple)
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .help("Search for \(title)")
        .accessibilityLabel("Tag \(title)")
    }
}

/// A web address, by its display text or icon. An `obsidian://` link runs in the app, never in Obsidian.app.
struct BaseURLValue: View {
    let address: String
    let display: BaseLink.Display?
    let vault: VaultModel
    let source: String?

    var body: some View {
        Button {
            vault.openLink(address, from: source)
        } label: {
            label
                .lineLimit(1)
        }
        .buttonStyle(.link)
        .help(address)
    }

    @ViewBuilder private var label: some View {
        switch display {
        case .icon(let name)?:
            BaseIconValue(name: name)
        case .text(let text)? where !text.isEmpty:
            Text(text)
        default:
            Text(address)
        }
    }
}

/// An `image()` value: a small picture of a file in the vault or of a web address.
struct BaseImageValue: View {
    let source: String
    let vault: VaultModel
    @State private var image: NSImage?
    @State private var failed = false

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .clipShape(.rect(cornerRadius: 3))
            } else {
                Image(systemName: failed ? "photo.badge.exclamationmark" : "photo")
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(maxWidth: 64, maxHeight: 22, alignment: .leading)
        .help(source)
        .accessibilityLabel("Image \((source as NSString).lastPathComponent)")
        .task(id: source) {
            failed = false
            guard let location = location else {
                failed = true
                return
            }
            image = await EmbedImageLoader.shared.image(at: location)?.image
            failed = image == nil
        }
    }

    private var location: ImageLocation? {
        if let url = URL(string: source), let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme) {
            return .web(url)
        }
        let file = vault.tree.item(atPath: source) ?? vault.resolver.resolve(baseCellLink: source)?.file
        return file.map { .file($0.url) }
    }
}

/// An `icon()` value: the SF Symbol for its Lucide name, or a placeholder for a name the app doesn't know.
struct BaseIconValue: View {
    let name: String

    var body: some View {
        let symbol = LucideSymbols.systemName(for: name)
        Image(systemName: symbol ?? LucideSymbols.unknown)
            .foregroundStyle(symbol == nil ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.primary))
            .help(symbol == nil ? "“\(name)” isn't an icon this app knows" : name)
            .accessibilityLabel(name)
    }
}

extension VaultModel {
    /// The file a link in a base cell points to: from the note the row stands for, as a click in that note
    /// would find it, or else as a path in the vault the way `follow(_:)` reads a cell's link.
    func file(for link: BaseLink, from source: String?) -> VaultItem? {
        if let source, let file = resolver.resolve(link.wikiLink, from: source) { return file }
        return resolver.resolve(baseCellLink: link.target)?.file
    }

    /// Opens an address a base shows. An `obsidian://` link runs here, like one in a note, and anything else goes to
    /// its own app.
    func openLink(_ address: String, from source: String?) {
        guard let url = URL(string: address) else {
            NSSound.beep()
            return
        }
        if let link = NoteLink(url: url) {
            follow(link, from: source)
        } else {
            NSWorkspace.shared.open(url)
        }
    }
}
