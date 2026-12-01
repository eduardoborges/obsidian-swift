import Foundation

extension BaseFile.View {
    /// The settings of the cards, list and kanban layouts, under the keys Obsidian's View settings menu writes and
    /// read the way Obsidian 1.15 reads them. `BaseFileWriter.setting(_:inView:of:)` writes them as that menu does.
    public struct Layout: Equatable, Sendable {
        public enum ListMarkers: String, CaseIterable, Sendable {
            case bullet, number, none
        }

        /// The values one of Obsidian's sliders for these settings can take.
        public struct Slider: Sendable {
            public let range: ClosedRange<Double>
            public let step: Double

            /// `value` kept in the range and moved to the nearest step from its start, as the slider would give it.
            /// Rounded to hundredths, so a step like 0.05 doesn't leave `0.30000000000000004`.
            public func snapped(_ value: Double) -> Double {
                let clamped = min(max(value, range.lowerBound), range.upperBound)
                let stepped = range.lowerBound + ((clamped - range.lowerBound) / step).rounded() * step
                return (min(stepped, range.upperBound) * 100).rounded() / 100
            }
        }

        public static let cardSizeSlider = Slider(range: 50...800, step: 10)
        public static let columnWidthSlider = Slider(range: 200...500, step: 10)
        public static let imageAspectRatioSlider = Slider(range: 0.25...2.5, step: 0.05)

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

/// What a card shows at its top when its view names an `image` column: a picture from the vault or the web, or a
/// plain color.
public enum BaseCover: Equatable, Sendable {
    case file(VaultItem)
    case web(URL)
    /// `#RRGGBB`, as written.
    case color(String)

    /// The cover `value` gives the card of the file at `source`, read as Obsidian reads it. A list counts as its
    /// first item. A link or a file has to be an image in the vault. Text can be a web address, a color such as
    /// `#3A7D44`, or the path of an image, which resolves from `source` like a link's.
    public static func cover(for value: BaseValue, from source: String, resolver: LinkResolver) -> BaseCover? {
        var value = value
        while case .list(let items) = value {
            guard let first = items.first else { return nil }
            value = first
        }
        let file: VaultItem?
        switch value {
        case .file(let path):
            file = resolver.file(atPath: path)
        case .link(let link):
            file = resolver.resolve(link.wikiLink, from: source) ?? resolver.resolve(baseCellLink: link.target)?.file
        // Obsidian's web addresses, images, icons and markup are all text underneath, and its covers read that text.
        case .string(let text), .url(let text, _), .image(let text), .icon(let text), .html(let text):
            if text.hasPrefix("http://") || text.hasPrefix("https://") {
                return URL(string: text).map(BaseCover.web)
            }
            if text.wholeMatch(of: /#[0-9a-fA-F]{6}/) != nil {
                return .color(text)
            }
            file = text.isEmpty ? nil : resolver.resolve(WikiLink(target: text), from: source)
        default:
            return nil
        }
        guard let file, FileFormat(path: file.path) == .image else { return nil }
        return .file(file)
    }
}

extension BaseTable {
    /// The groups a cards or list view draws: only those with rows, as in Obsidian. A group that `groupOrder` lists
    /// and no file is in yet still shows on a kanban board, as a column to drop cards in.
    public var filledGroups: [Group]? {
        groups?.filter { !$0.rows.isEmpty }
    }
}

/// A row of a list view: the values it shows and its number.
public struct BaseListItem: Identifiable, Sendable {
    public let row: BaseTable.Row
    /// The indexes in `row.cells` of the values shown, in the view's order.
    public let cells: [Int]
    /// Counted from 1 in each group, over the rows shown.
    public let number: Int
    public var id: String { row.id }
}

extension BaseFile.View.Layout {
    /// The items a list view shows for one group's `rows`, as Obsidian's list does: a row shows its values that
    /// aren't empty, and a row left with none is skipped and takes no number. With the properties indented, a row
    /// whose first value is empty is skipped too, since that value is the line the others hang under.
    public func listItems(_ rows: [BaseTable.Row]) -> [BaseListItem] {
        var items: [BaseListItem] = []
        for row in rows {
            let filled = row.cells.indices.filter { !row.cells[$0].isEmpty }
            if filled.isEmpty || indentsProperties && filled.first != 0 { continue }
            items.append(BaseListItem(row: row, cells: filled, number: items.count + 1))
        }
        return items
    }
}
