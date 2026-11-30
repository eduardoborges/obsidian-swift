import SwiftUI
import VaultKit

extension View {
    /// Lets a header be dragged onto another to move its column there, which writes the view's `order`. Dropped on
    /// the left half of a header, the column goes before it, and on the right half after it. The header a drag is
    /// over is tinted.
    func reorderableColumn(_ column: BaseTable.Column, document: BaseDocument, dropTarget: Binding<String?>) -> some View {
        modifier(ColumnReordering(column: column, document: document, dropTarget: dropTarget))
    }
}

private struct ColumnReordering: ViewModifier {
    let column: BaseTable.Column
    let document: BaseDocument
    @Binding var dropTarget: String?
    @State private var width: CGFloat = 0

    /// Marks the dragged text as a column, so a header ignores other text dropped on it.
    private static let prefix = "obsidian-swift-base-column:"

    func body(content: Content) -> some View {
        if document.canReorderColumns {
            content
                .draggable(Self.prefix + column.key) {
                    Text(column.title)
                        .font(.system(size: 12, weight: .medium))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(.regularMaterial, in: .rect(cornerRadius: 6))
                }
                .dropDestination(for: String.self) { items, location in
                    guard let item = items.first, item.hasPrefix(Self.prefix) else { return false }
                    let key = String(item.dropFirst(Self.prefix.count))
                    return document.moveColumn(key, beside: column.key, after: location.x > width / 2)
                } isTargeted: { isTargeted in
                    if isTargeted {
                        dropTarget = column.key
                    } else if dropTarget == column.key {
                        dropTarget = nil
                    }
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
                .background(dropTarget == column.key ? Color.accentColor.opacity(0.15) : .clear)
        } else {
            content
        }
    }
}
