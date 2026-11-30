import Foundation

extension SearchResults {
    /// The same results with the files in `excluded` moved to the end of each section, keeping their order.
    /// Obsidian's Excluded files are meant to be less noticeable.
    public func rankingLast(_ excluded: ExcludedFiles) -> SearchResults {
        guard !excluded.filters.isEmpty else { return self }
        func reordered(_ results: [SearchResult]) -> [SearchResult] {
            results.filter { !excluded.contains($0.item.path) } + results.filter { excluded.contains($0.item.path) }
        }
        return SearchResults(nameMatches: reordered(nameMatches), contentMatches: reordered(contentMatches))
    }
}
