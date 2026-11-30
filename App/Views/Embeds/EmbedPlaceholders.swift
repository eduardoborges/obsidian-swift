import SwiftUI
import VaultKit

/// A file that reading view can't show in place yet, as a chip with its icon and name. A click opens it.
struct EmbedFileChip: View {
    let request: EmbedRequest
    var systemImage: String?
    var help: String?
    /// What a click does, when it isn't opening the file in the app.
    var action: (() -> Void)?

    var body: some View {
        let name = request.file.url.lastPathComponent
        Button(action: action ?? request.open) {
            Label {
                Text(name)
                    .lineLimit(1)
                    .truncationMode(.middle)
            } icon: {
                Image(systemName: systemImage ?? request.kind.symbol)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 10))
            .contentShape(.rect(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .pointerStyle(.link)
        .help(help ?? "Open “\(name)”")
        .accessibilityLabel("\(request.kind.title), \(name)")
        .contextMenu { EmbedFileMenu(request: request) }
    }
}

/// An embedded note, base or canvas, until a view for its kind is registered in `EmbedViews`.
struct EmbedCard: View {
    let request: EmbedRequest

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: request.kind.symbol)
                .font(.title2)
                .foregroundStyle(.secondary)
                .frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(request.file.name)
                    .fontWeight(.semibold)
                    .lineLimit(1)
                Text(detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 12)
            Button("Open", action: request.open)
                .help("Open “\(request.file.name)”")
                .accessibilityLabel("Open \(request.file.name)")
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.35), in: .rect(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.separator))
        .contextMenu { EmbedFileMenu(request: request) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Embedded \(request.kind.title.lowercased()) \(request.file.name)")
    }

    /// `Note › Heading` for an embed of part of a note, or a base's view.
    private var detail: String {
        guard let subpath = request.subpath, !subpath.isEmpty else { return request.kind.title }
        return "\(request.kind.title) › \(subpath)"
    }
}

/// The context menu of any embed that shows a vault file.
struct EmbedFileMenu: View {
    let request: EmbedRequest

    var body: some View {
        Button("Open", action: request.open)
        Button("Open in Default App", action: request.openInDefaultApp)
        Button("Show in Finder", action: request.showInFinder)
    }
}

extension EmbedKind {
    var symbol: String {
        switch self {
        case .image: "photo"
        case .pdf: "doc.richtext"
        case .video: "film"
        case .audio: "waveform"
        case .note: "doc.text"
        case .base: "tablecells"
        case .canvas: "rectangle.3.group"
        case .other: "doc"
        }
    }

    var title: String {
        switch self {
        case .image: "Image"
        case .pdf: "PDF"
        case .video: "Video"
        case .audio: "Audio"
        case .note: "Note"
        case .base: "Base"
        case .canvas: "Canvas"
        case .other: "File"
        }
    }
}
