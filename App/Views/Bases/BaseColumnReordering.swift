import SwiftUI
import VaultKit

extension View {
    /// Lets a header be dragged onto another to move its column there, which writes the view's `order`. The header
    /// a drag is over shows a line where the column will go.
    func reorderableColumn(_ column: BaseTable.Column, document: BaseDocument, dropTarget: Binding<String?>) -> some View {
        modifier(ColumnReordering(column: column, document: document, dropTarget: dropTarget))
    }
}

private struct ColumnReordering: ViewModifier {
    let column: BaseTable.Column
    let document: BaseDocument
    @Binding var dropTarget: String?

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
                .dropDestination(for: String.self) { items, _ in
                    guard let item = items.first, item.hasPrefix(Self.prefix) else { return false }
                    return document.moveColumn(String(item.dropFirst(Self.prefix.count)), onto: column.key)
                } isTargeted: { isTargeted in
                    if isTargeted {
                        dropTarget = column.key
                    } else if dropTarget == column.key {
                        dropTarget = nil
                    }
                }
                .overlay(alignment: .leading) {
                    if dropTarget == column.key {
                        Rectangle()
                            .fill(Color.accentColor)
                            .frame(width: 2)
                    }
                }
        } else {
            content
        }
    }
}
