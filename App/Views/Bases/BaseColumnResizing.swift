import SwiftUI
import VaultKit

/// The strip on a header's trailing edge. Dragging it resizes the column, which every cell follows as it moves, and
/// the width is saved when the drag ends. A double-click gives the column its own width back.
struct ColumnResizeHandle: View {
    let column: BaseTable.Column
    /// The width when the drag started.
    let width: CGFloat
    let document: BaseDocument
    @Binding var liveWidth: CGFloat?

    var body: some View {
        Rectangle()
            .fill(liveWidth == nil ? Color.clear : Color.accentColor)
            .frame(width: liveWidth == nil ? 6 : 2)
            .frame(width: 6)
            .contentShape(Rectangle())
            .pointerStyle(.columnResize)
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { drag in
                        liveWidth = max(CGFloat(BaseDocument.minimumColumnWidth), width + drag.translation.width)
                    }
                    .onEnded { _ in
                        if let liveWidth { document.setColumnWidth(Int(liveWidth.rounded()), forColumn: column.key) }
                        liveWidth = nil
                    }
            )
            .onTapGesture(count: 2) { document.setColumnWidth(nil, forColumn: column.key) }
            .help("Drag to resize “\(column.title)”. Double-click for its own width.")
            // Resize Column… in the header's menu does this for VoiceOver and the keyboard.
            .accessibilityHidden(true)
    }
}

extension View {
    /// Asks for a column's width in points, for Resize Column… in a header's menu.
    func columnResizeAlert(document: BaseDocument) -> some View {
        modifier(ColumnResizeAlert(document: document))
    }
}

private struct ColumnResizeAlert: ViewModifier {
    let document: BaseDocument
    @State private var text = ""

    func body(content: Content) -> some View {
        let key = document.columnToResize
        let title = key.flatMap { key in document.table?.columns.first { $0.key == key }?.title } ?? ""
        content
            .alert(
                "Resize “\(title)”",
                isPresented: Binding(get: { key != nil }, set: { if !$0 { document.columnToResize = nil } })
            ) {
                TextField("Width", text: $text)
                Button("Resize") {
                    if let key, let width { document.setColumnWidth(width, forColumn: key) }
                }
                .disabled(width == nil)
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("The width in points, a whole number of \(BaseDocument.minimumColumnWidth) or more.")
            }
            .onChange(of: key) { _, key in
                if let key { text = String(document.restingColumnWidth(of: key)) }
            }
    }

    /// The width typed, when it's one the column can take.
    private var width: Int? {
        Int(text.trimmingCharacters(in: .whitespaces)).flatMap { $0 >= BaseDocument.minimumColumnWidth ? $0 : nil }
    }
}
