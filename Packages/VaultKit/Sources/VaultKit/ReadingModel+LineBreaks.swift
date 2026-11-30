import Foundation

extension ReadingModel {
    /// Strict line breaks, for the inline builder several calls below `blocks(for:strictLineBreaks:)`, so the
    /// setting doesn't have to pass through every block parser on the way.
    @TaskLocal static var softBreaksAreSpaces = false
}
