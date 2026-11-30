import SwiftUI
import VaultKit

/// The view a fenced code block shows as in reading view, by its language, in place of its code. A package that
/// renders a language adds its line here, as ```base does.
enum CodeBlockViews {
    static let registered: [String: (_ code: String, _ context: BlockContext) -> AnyView] = [
        "base": { AnyView(BaseEmbedView.view(forCodeBlock: $0, context: $1)) },
        "mermaid": { AnyView(MermaidView(source: $0, context: $1)) },
        "query": { AnyView(QueryBlockView(query: $0, context: $1)) },
    ]
}
