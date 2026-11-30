import Foundation

extension BaseFile.View {
    /// The settings of the cards, list and kanban layouts, under the keys Obsidian's View settings menu writes and
    /// read the way Obsidian 1.15 reads them. The help pages don't list these keys, so the app reads them and never
    /// writes them.
    public struct Layout: Equatable, Sendable {
        public enum ListMarkers: String, Sendable {
            case bullet, number, none
        }

        /// The column whose value is a card's cover, like `cover`, `formula.capa` or `file.file`.
        public var image: String?
        /// `imageFit: contain` shows the whole image inside the cover. Otherwise the image fills it and is cropped.
        public var imageFitsInside = false
        /// The cover's height over its width, or `nil` for the layout's own.
        public var imageAspectRatio: Double?
        /// The narrowest a card gets, in points. Cards grow to fill their row.
        public var cardSize: Double?
        /// A kanban column's width, in points.
        public var columnWidth: Double?
        public var markers: ListMarkers = .bullet
        /// Lists a row's other properties under its first one, instead of after it on the same line.
        public var indentsProperties = false
        /// What goes between a row's properties on one line, or `nil` for the list's own.
        public var separator: String?

        public init() {}

        /// A number above 0 counts, and anything else leaves the default, as in Obsidian.
        init(_ view: [String: Any]) {
            image = (view["image"] as? String).flatMap { $0.isEmpty ? nil : BaseFile.columnKey($0) }
            imageFitsInside = view["imageFit"] as? String == "contain"
            imageAspectRatio = Self.positiveNumber(view["imageAspectRatio"])
            cardSize = Self.positiveNumber(view["cardSize"])
            columnWidth = Self.positiveNumber(view["columnWidth"])
            markers = (view["markers"] as? String).flatMap(ListMarkers.init(rawValue:)) ?? .bullet
            indentsProperties = Self.isTruthy(view["indentProperties"])
            separator = Self.isTruthy(view["separator"]) ? Self.text(of: view["separator"]) : nil
        }

        public static let defaultCardSize = 200.0
        public static let defaultColumnWidth = 280.0
        public static let defaultSeparator = ", "

        public var cardWidth: Double { cardSize ?? Self.defaultCardSize }
        public var kanbanColumnWidth: Double { columnWidth ?? Self.defaultColumnWidth }
        public var listSeparator: String { separator ?? Self.defaultSeparator }

        /// A card's cover is square unless the view says otherwise, and a kanban card's is half as tall as it's wide.
        public func coverAspectRatio(forType type: String) -> Double {
            imageAspectRatio ?? (type == "kanban" ? 0.5 : 1)
        }

        private static func positiveNumber(_ value: Any?) -> Double? {
            let number: Double? = switch value {
            case is Bool: nil
            case let int as Int: Double(int)
            case let double as Double: double
            default: nil
            }
            return number.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        }

        /// JavaScript's truthiness, which Obsidian applies to these settings.
        private static func isTruthy(_ value: Any?) -> Bool {
            switch value {
            case nil, is NSNull: false
            case let bool as Bool: bool
            case let int as Int: int != 0
            case let double as Double: double != 0 && !double.isNaN
            case let string as String: !string.isEmpty
            default: true
            }
        }

        private static func text(of value: Any?) -> String {
            if let string = value as? String { return string }
            return BaseValue(yaml: value).text
        }
    }
}
