import Foundation
import Yams

extension BaseFile.View.Layout {
    /// A value picked for one of the settings Obsidian's Configure view menu shows for a cards, list or kanban view.
    public enum Setting: Equatable, Sendable {
        case cardSize(Double)
        case columnWidth(Double)
        case imageAspectRatio(Double)
        /// The column whose value is a card's cover, like `cover` or `formula.capa`, or `nil` for no cover.
        case image(String?)
        case imageFitsInside(Bool)
        case markers(ListMarkers)
        case indentsProperties(Bool)
        case separator(String)
    }
}

extension BaseFileWriter {
    /// Writes a layout setting into view `index` the way Obsidian 1.15's Configure view menu does. A slider writes
    /// its number even when it's the default, kept to the slider's range and steps. Cover takes `imageFit` out
    /// and Contain writes it. The image property goes in as its full id, like `note.cover`, and no cover takes
    /// `image` out. The markers, the toggle and the separator write what was picked, an empty separator included.
    /// A new key goes after the view's last one, where Obsidian puts it.
    public static func setting(_ setting: BaseFile.View.Layout.Setting, inView index: Int, of original: String) throws(BaseError) -> String {
        typealias Layout = BaseFile.View.Layout
        let key: String
        let value: Node?
        switch setting {
        case .cardSize(let size):
            (key, value) = ("cardSize", .integer(Int(Layout.cardSizeSlider.snapped(size))))
        case .columnWidth(let width):
            (key, value) = ("columnWidth", .integer(Int(Layout.columnWidthSlider.snapped(width))))
        case .imageAspectRatio(let ratio):
            (key, value) = ("imageAspectRatio", number(Layout.imageAspectRatioSlider.snapped(ratio)))
        case .image(let column):
            (key, value) = ("image", column.map { .text(BaseFile.columnSizeKey(for: BaseFile.columnKey($0))) })
        case .imageFitsInside(let fitsInside):
            (key, value) = ("imageFit", fitsInside ? .text("contain") : nil)
        case .markers(let markers):
            (key, value) = ("markers", .text(markers.rawValue))
        case .indentsProperties(let indents):
            (key, value) = ("indentProperties", .boolean(indents))
        case .separator(let separator):
            (key, value) = ("separator", .text(separator))
        }
        guard let value else {
            _ = try viewSettings(index, of: original)
            return try write(original) { _ throws(BaseError) in RemoveKeyChange(path: ["views", .index(index), .key(key)]) }.text
        }
        return try settingViewKey(key, of: index, to: value, in: original)
    }

    /// A whole number as an integer, as JavaScript writes it, and any other as a decimal.
    private static func number(_ value: Double) -> Node {
        value == value.rounded() ? .integer(Int(value)) : .scalar(.init(BaseValue.plain(value), Tag(.float)))
    }
}

extension BaseFile.View.Layout {
    /// The layout as it reads once `setting` is written, for the preview while a slider is dragged.
    public func applying(_ setting: Setting) -> Self {
        var layout = self
        switch setting {
        case .cardSize(let size): layout.cardSize = Self.cardSizeSlider.snapped(size)
        case .columnWidth(let width): layout.columnWidth = Self.columnWidthSlider.snapped(width)
        case .imageAspectRatio(let ratio): layout.imageAspectRatio = Self.imageAspectRatioSlider.snapped(ratio)
        case .image(let column): layout.image = column.map(BaseFile.columnKey)
        case .imageFitsInside(let fitsInside): layout.imageFitsInside = fitsInside
        case .markers(let markers): layout.markers = markers
        case .indentsProperties(let indents): layout.indentsProperties = indents
        case .separator(let separator): layout.separator = separator.isEmpty ? nil : separator
        }
        return layout
    }
}
