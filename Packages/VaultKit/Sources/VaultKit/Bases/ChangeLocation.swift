import Foundation

extension BaseFile {
    /// Where a change to a base shows in its table.
    public struct ChangeLocation: Equatable, Sendable {
        public let view: Int
        /// The column that was added, removed or given another formula or name, or whose summary changed.
        /// `nil` when the view changed some other way, like its grouping.
        public let column: String?
        /// Whether `column`'s summary changed rather than the column itself.
        public let isSummary: Bool
    }

    /// Where the change from this base to `other` shows, so Undo and Redo can bring it into view. That's
    /// view `current` when it shows the change, and otherwise the first view that does. A view shows the
    /// change when its own settings differ, or when it shows, sorts or groups by a column whose formula or
    /// display name differs. `nil` when no view does, as with a formula that only a filter reads.
    public func location(ofChangeTo other: BaseFile, preferring current: Int) -> ChangeLocation? {
        let changedColumns = changedColumns(comparedTo: other)

        func location(inView index: Int) -> ChangeLocation? {
            let after = other.views[index]
            guard views.indices.contains(index) else { return ChangeLocation(view: index, column: nil, isSummary: false) }
            let before = views[index]
            let columns = after.order + before.order.filter { !after.order.contains($0) }
            if let column = columns.first(where: { changedColumns.contains($0) || before.order.contains($0) != after.order.contains($0) }) {
                return ChangeLocation(view: index, column: column, isSummary: false)
            }
            if let column = columns.first(where: { before.summaries[$0] != after.summaries[$0] }) {
                return ChangeLocation(view: index, column: column, isSummary: true)
            }
            let ordering = (before.sort + after.sort + [before.groupBy, after.groupBy].compactMap { $0 }).map(\.property)
            if before != after || ordering.contains(where: changedColumns.contains) {
                return ChangeLocation(view: index, column: nil, isSummary: false)
            }
            return nil
        }

        if other.views.indices.contains(current), let location = location(inView: current) {
            return location
        }
        return other.views.indices.lazy.compactMap(location(inView:)).first
    }

    /// The column keys whose formula or display name differs in `other`.
    private func changedColumns(comparedTo other: BaseFile) -> Set<String> {
        let formulas = Set(formulas.keys).union(other.formulas.keys).filter { self.formulas[$0] != other.formulas[$0] }
        let names = Set(displayNames.keys).union(other.displayNames.keys).filter { displayNames[$0] != other.displayNames[$0] }
        return Set(formulas.map { "formula." + $0 }).union(names)
    }
}
