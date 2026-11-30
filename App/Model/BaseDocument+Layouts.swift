import Foundation
import VaultKit

/// What the cards, list and kanban layouts do besides showing rows.
extension BaseDocument {
    /// How the view on screen draws. A map view, which needs Obsidian's Maps plugin, and a type this app doesn't
    /// know draw as a table, with `viewTypeNote` over them.
    var layoutKind: BaseViewKind {
        guard let kind = currentView.flatMap({ BaseViewKind(rawValue: $0.type) }), kind != .kanban else { return .table }
        return kind
    }
}
