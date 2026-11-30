import Foundation

/// Adds text to a note the way `obsidian://new` with `append` or `prepend` does: at the end or start of the
/// note, or of the section under a heading, set apart by `spacing`, with the added text's properties merged
/// into the note's.
public enum NoteInsertion {
    public enum Position: Sendable {
        case end, start
    }

    public static func inserting(
        _ content: String, into text: String, at position: Position,
        heading: String? = nil, spacing: ObsidianURI.Spacing = .auto
    ) -> String {
        let text = PropertyMerge.merging(content, into: text)
        let body = String(Frontmatter.body(of: content))
        let bodyStart = Frontmatter.find(in: text)?.blockRange.upperBound ?? text.startIndex

        guard let heading else {
            return insert(body, in: text, region: bodyStart..<text.endIndex, at: position, spacing: spacing)
        }
        if let section = AnchorLocator.section(under: [heading], in: text), section.lowerBound >= bodyStart {
            // A heading on the note's last line, without a line break, needs one before its content.
            guard section.lowerBound == text.endIndex, text.last?.isNewline == false else {
                return insert(body, in: text, region: section, at: position, spacing: spacing)
            }
            let opened = text + "\n"
            let inserted = insert(body, in: opened, region: opened.endIndex..<opened.endIndex, at: position, spacing: spacing)
            // The note didn't end with a line break, so it doesn't now either.
            return inserted.last?.isNewline == true ? String(inserted.dropLast()) : inserted
        }
        // Obsidian's help doesn't say what a missing heading does. The URI plan only gets here for a note it
        // creates, such as today's note from a template without the heading. The section goes at the end, whether
        // appending or prepending, so the content sits under its heading and the template's text doesn't.
        let section = "## \(heading.trimmingCharacters(in: .whitespaces))\n" + body
        return insert(section, in: text, region: bodyStart..<text.endIndex, at: .end, spacing: .auto)
    }

    /// `region` holds whole lines: it starts at a line's start and ends at a line's start or the end of `text`.
    private static func insert(
        _ body: String, in text: String, region: Range<String.Index>, at position: Position, spacing: ObsidianURI.Spacing
    ) -> String {
        let before = text[..<region.lowerBound]
        let existing = text[region]
        let after = text[region.upperBound...]
        let separator = switch spacing {
        case .auto: "\n\n"
        case .newline: "\n"
        case .inline: ""
        }

        switch position {
        case .end:
            // Blank lines at the end of the section stay after the added text, before what follows.
            var head = existing[existing.startIndex..<existing.startIndex]
            var tail = existing
            if let last = existing.lastIndex(where: { !$0.isWhitespace }) {
                let lineEnd = existing[last...].firstIndex(where: \.isNewline) ?? existing.endIndex
                head = existing[..<lineEnd]
                tail = existing[lineEnd...]
            }
            let ending = tail.isEmpty && needsLineBreak(followedBy: after, in: existing, precededBy: before) ? "\n" : String(tail)
            return before + head + (head.isEmpty ? "" : separator) + body + ending + after
        case .start:
            // Blank lines at the top of the section stay above the added text.
            let contentStart = existing.firstIndex { !$0.isNewline } ?? existing.endIndex
            let lead = existing[..<contentStart]
            let rest = existing[contentStart...]
            guard rest.contains(where: { !$0.isWhitespace }) else {
                let ending = rest.isEmpty && needsLineBreak(followedBy: after, in: existing, precededBy: before) ? "\n" : String(rest)
                return before + lead + body + ending + after
            }
            return before + lead + body + separator + rest + after
        }
    }

    /// Whether the added text needs a line break after it: before a heading that follows, or at the end of a note
    /// that ended with one.
    private static func needsLineBreak(followedBy after: Substring, in region: Substring, precededBy before: Substring) -> Bool {
        !after.isEmpty || (region.allSatisfy(\.isNewline) && before.last?.isNewline == true)
    }
}

/// Merges the properties of a template, or of content added through a URI, into a note's, by Obsidian 1.15.1's
/// rule (`xg` in its source). The template's value wins a clash, except that a null leaves the note's value, two
/// lists join without repeats, and two maps keep the note's. A note's value that is empty, `0` or `false` always
/// takes the template's. The note's lines change only where a property is added or replaced, and a property
/// taken from the template is written as the template writes it.
public enum PropertyMerge {
    /// `source` is the template or content, frontmatter and all. A note without frontmatter gets the source's
    /// block as written, comments and empty values included.
    public static func merging(_ source: String, into text: String) -> String {
        guard let block = Frontmatter.find(in: source) else { return text }
        guard Frontmatter.find(in: text) != nil else {
            let written = String(source[block.blockRange])
            return written + (written.last?.isNewline == true ? "" : "\n") + text
        }
        let incoming = NoteProperties.read(source)
        let existing = NoteProperties.read(text)
        // A frontmatter that can't be read as properties can't be merged line by line.
        guard incoming.problem == nil, existing.problem == nil, !existing.isJSON else { return text }

        let sourceYAML = String(source[block.yamlRange])
        let sourceLines = try? YAMLLines(sourceYAML)
        var result = text
        for property in incoming.properties {
            switch outcome(of: existing[property.key]?.value, merging: property.value) {
            case .keep:
                break
            case .take:
                result = writing(property, from: sourceYAML, sourceLines, into: result)
            case .addItems(let items):
                for item in items {
                    result = PropertyWriter.addingItem(item, to: property.key, in: result)
                }
            }
        }
        return result
    }

    enum Outcome: Equatable {
        case keep, take
        case addItems([BaseValue])
    }

    /// What happens to one property: `current` is the note's value, nil when it lacks the property.
    static func outcome(of current: BaseValue?, merging incoming: BaseValue) -> Outcome {
        guard let current, current.isTruthy else { return .take }
        switch (current, incoming) {
        case (.list(let items), .list(let added)):
            var new: [BaseValue] = []
            for item in added where !items.contains(item) && !new.contains(item) {
                new.append(item)
            }
            return .addItems(new)
        case (_, .null):
            return .keep
        case (.object, .object):
            // Obsidian merges two maps key by key, which needs nested lines this can't write.
            return .keep
        default:
            return .take
        }
    }

    /// Writes the property with the source's own lines, so `data: 2026-11-30` stays unquoted and `obs:` stays
    /// empty: in the place of the note's when it has one, and last otherwise.
    private static func writing(
        _ property: FrontmatterProperty, from sourceYAML: String, _ sourceLines: YAMLLines?, into text: String
    ) -> String {
        guard let sourceLines, let entry = sourceLines.root[property.key], entry.startsLine,
              let frontmatter = Frontmatter.find(in: text) else {
            return PropertyWriter.setting(property.key, to: property.value, in: text)
        }
        var written = String(sourceYAML[sourceLines.lines[entry.line].start..<sourceLines.lines[entry.lastLine].next])
        if written.last?.isNewline != true { written += "\n" }
        if text.contains("\r\n") {
            written = written.replacing("\r\n", with: "\n").replacing("\n", with: "\r\n")
        }

        var yaml = String(text[frontmatter.yamlRange])
        if NoteProperties.read(text)[property.key] == nil {
            yaml += written
        } else {
            guard let noteLines = try? YAMLLines(yaml), let current = noteLines.root[property.key], current.startsLine else {
                return PropertyWriter.setting(property.key, to: property.value, in: text)
            }
            yaml.replaceSubrange(noteLines.lines[current.line].start..<noteLines.lines[current.lastLine].next, with: written)
        }
        return String(text[..<frontmatter.yamlRange.lowerBound]) + yaml + String(text[frontmatter.yamlRange.upperBound...])
    }
}

extension TextEdit {
    /// One edit that turns `old` into `new`: the part between what they share at the start and at the end. Nil
    /// when they're the same. Lets a whole-text change go through the editor as one small edit, so the caret and
    /// undo stay with the text around it.
    public static func change(from old: String, to new: String) -> TextEdit? {
        guard old != new else { return nil }
        let oldUnits = Array(old.utf16)
        let newUnits = Array(new.utf16)
        var prefix = 0
        while prefix < oldUnits.count, prefix < newUnits.count, oldUnits[prefix] == newUnits[prefix] {
            prefix += 1
        }
        var suffix = 0
        while suffix < oldUnits.count - prefix, suffix < newUnits.count - prefix,
              oldUnits[oldUnits.count - 1 - suffix] == newUnits[newUnits.count - 1 - suffix] {
            suffix += 1
        }
        // A cut between the halves of a surrogate pair would leave half a character on each side.
        func splitsPair(_ units: [UInt16], at index: Int) -> Bool {
            index > 0 && index < units.count && UTF16.isTrailSurrogate(units[index])
        }
        while prefix > 0, splitsPair(oldUnits, at: prefix) || splitsPair(newUnits, at: prefix) {
            prefix -= 1
        }
        while suffix > 0, splitsPair(oldUnits, at: oldUnits.count - suffix) || splitsPair(newUnits, at: newUnits.count - suffix) {
            suffix -= 1
        }
        let range = NSRange(location: prefix, length: oldUnits.count - prefix - suffix)
        let replacement = String(decoding: newUnits[prefix..<(newUnits.count - suffix)], as: UTF16.self)
        return TextEdit(range: range, replacement: replacement, caret: nil)
    }
}
