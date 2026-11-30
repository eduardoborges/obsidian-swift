import Foundation

extension NoteLines {
    /// Where the zero-based `lines` of `old` are in `new`, when one edit made `new` out of `old`, as a property
    /// changed in reading view, typing in the source editor or a save from elsewhere does. When the edit keeps the
    /// number of lines, as checking a task's box does, every line keeps its number. Otherwise the edit is what's
    /// left once the lines the two texts start and end with are set aside: lines before it stay put, lines after
    /// it move by the lines it added or took away, and lines inside it are dropped.
    public static func map(_ lines: [Int], from old: String, to new: String) -> [Int] {
        guard old != new else { return lines }
        let before = LineTable(old)
        let after = LineTable(new)
        let existing = lines.filter { $0 >= 0 && $0 < before.count }
        guard before.count != after.count else { return existing }
        let shared = min(before.count, after.count)
        var leading = 0
        while leading < shared, before[leading] == after[leading] {
            leading += 1
        }
        var trailing = 0
        while trailing < shared - leading, before[before.count - 1 - trailing] == after[after.count - 1 - trailing] {
            trailing += 1
        }
        return existing.compactMap { line in
            if line < leading { return line }
            if line >= before.count - trailing { return line + after.count - before.count }
            return nil
        }
    }
}

/// The lines of a text, without their line breaks, which are LF, CR and CRLF as `NoteLines` counts them.
private struct LineTable {
    private let units: [UInt16]
    private let ranges: [Range<Int>]

    init(_ text: String) {
        units = Array(text.utf16)
        var ranges: [Range<Int>] = []
        var start = 0
        var index = 0
        while index < units.count {
            let unit = units[index]
            guard unit == 0x0A || unit == 0x0D else {
                index += 1
                continue
            }
            ranges.append(start..<index)
            index += unit == 0x0D && index + 1 < units.count && units[index + 1] == 0x0A ? 2 : 1
            start = index
        }
        ranges.append(start..<units.count)
        self.ranges = ranges
    }

    var count: Int { ranges.count }

    subscript(line: Int) -> ArraySlice<UInt16> {
        units[ranges[line]]
    }
}
