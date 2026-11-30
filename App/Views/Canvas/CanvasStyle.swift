import SwiftUI
import VaultKit

extension CanvasColor {
    /// The system color of a preset (red, orange, yellow, green, cyan and purple, from 1 to 6), or the hex
    /// color as written. `nil` for a value the app can't read, which draws in the default color.
    var color: Color? {
        if let preset {
            return switch preset {
            case .red: .red
            case .orange: .orange
            case .yellow: .yellow
            case .green: .green
            case .cyan: .cyan
            case .purple: .purple
            }
        }
        guard let rgb else { return nil }
        return Color(.sRGB, red: Double(rgb.red) / 255, green: Double(rgb.green) / 255, blue: Double(rgb.blue) / 255)
    }
}

/// Sizes on the board, in canvas units unless they say otherwise.
enum CanvasMetrics {
    static let cornerRadius: CGFloat = 8
    static let borderWidth: CGFloat = 2
    /// The board, and the cards, which hide the grid and the edges under them.
    static let background = Color(nsColor: .textBackgroundColor)
    static let defaultColor = Color.secondary
    /// Card labels show a file's name or a page's address above the card.
    static let cardLabelSize: CGFloat = 13
    static let cardLabelHeight: CGFloat = 22

    /// Group labels never get smaller than 11 points on screen, so a board zoomed far out still names its
    /// groups.
    static func groupLabelSize(zoom: CGFloat) -> CGFloat {
        max(16, 11 / zoom)
    }

    static func groupLabelHeight(zoom: CGFloat) -> CGFloat {
        groupLabelSize(zoom: zoom) * 1.6
    }

    /// The selection ring: 2 points on screen at any zoom.
    static func selectionWidth(zoom: CGFloat) -> CGFloat {
        2 / zoom
    }

    /// Where a node's label sits, above its top edge. `nil` for a node without one.
    static func labelFrame(of node: CanvasNode, zoom: CGFloat) -> CGRect? {
        let height: CGFloat
        switch node.content {
        case .group(let label, _, _):
            guard let label, !label.isEmpty else { return nil }
            height = groupLabelHeight(zoom: zoom)
        case .file, .link:
            height = cardLabelHeight
        case .text, .unknown:
            return nil
        }
        return CGRect(x: CGFloat(node.x), y: CGFloat(node.y) - height, width: CGFloat(node.width), height: height)
    }
}

extension CanvasNode {
    /// The node's own color, or `nil` for the default.
    var tint: Color? {
        color?.color
    }

    /// What a label above the card says: a file's name, or a page's address.
    var labelText: String? {
        switch content {
        case .file(let path, let subpath):
            // A note goes by its name alone, as in the sidebar.
            var name = path.split(separator: "/").last.map(String.init) ?? path
            if name.lowercased().hasSuffix(".md") {
                name = String(name.dropLast(3))
            }
            guard let part = subpath.flatMap({ LinkSubpath(CanvasViewer.withoutHash($0)) }) else { return name }
            return "\(name) › \(part.displayText)"
        case .link(let address):
            return address
        case .group(let label, _, _):
            return label
        case .text, .unknown:
            return nil
        }
    }

    /// What VoiceOver says for the card.
    var accessibilityTitle: String {
        switch content {
        case .text(let text):
            let firstLine = text.split(whereSeparator: \.isNewline).first.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "#>-* ")) }
            return "Text card" + (firstLine.map { ", \($0)" } ?? "")
        case .file(let path, _):
            return "File card, \(labelText ?? path)"
        case .link(let address):
            return "Web page card, \(address)"
        case .group(let label, _, _):
            return "Group" + (label.map { ", \($0)" } ?? "")
        case .unknown(let type):
            return type.isEmpty ? "Card without a type" : "Card of unknown type \(type)"
        }
    }
}
