import Foundation

/// Adds text to a note the way `obsidian://new` with `append` or `prepend` does: at the end or start of the
/// note, or of the section under a heading, set apart by `spacing`, with the added text's properties merged
/// into the note's. The text goes in as Obsidian 1.15.1's `insertIntoFile` puts it, line breaks and all, except
/// that the line breaks it adds are the note's own.
public enum NoteInsertion {
    public enum Position: Sendable {
        case end, start
    }

    public static func inserting(
        _ content: String, into text: String, at position: Position,
        heading: String? = nil, spacing: ObsidianURI.Spacing = .auto
    ) -> String {
        let newline = text.contains("\r\n") ? "\r\n" : "\n"
        let text = PropertyMerge.merging(content, into: text)
        let body = String(Frontmatter.body(of: content))
        let bodyStart = Frontmatter.find(in: text)?.blockRange.upperBound ?? text.startIndex
        let head = String(text[..<bodyStart])
        let existing = String(text[bodyStart...])

        guard let heading else {
            let joined = position == .start
                ? join(body, existing, spacing: spacing, newline: newline)
                : join(existing, body, spacing: spacing, newline: newline)
            return head + joined
        }
        if let section = AnchorLocator.section(under: [heading], in: text), section.lowerBound >= bodyStart {
            return insert(body, in: text, section: section, at: position, spacing: spacing, newline: newline)
        }
        // Obsidian leaves the note alone and reports the missing heading. The URI plan only gets here for a note it
        // creates, such as today's note from a template without the heading, and rather than lose the content
        // there, it goes at the end under the heading.
        let section = "## \(heading.trimmingCharacters(in: .whitespaces))" + newline + body
        return head + join(existing, section, spacing: .auto, newline: newline)
    }

    /// `first` then `second`, as `insertIntoFile` joins a whole note and the added text. Automatic spacing leaves
    /// one blank line between them, adding only the line breaks that aren't there.
    private static func join(_ first: String, _ second: String, spacing: ObsidianURI.Spacing, newline: String) -> String {
        switch spacing {
        case .newline:
            return first + newline + second
        case .inline:
            return first + second
        case .auto:
            guard !first.isEmpty, !second.isEmpty else { return first + second }
            let seam = Array(first.suffix(2) + second.prefix(2))
            if zip(seam, seam.dropFirst()).contains(where: { $0.isNewline && $1.isNewline }) {
                return first + second
            }
            if first.last?.isNewline == true || second.first?.isNewline == true {
                return first + newline + second
            }
            return first + newline + newline + second
        }
    }

    /// The text added to the section under a heading, as `insertIntoHeadingSection` adds it: prepended, or put in an
    /// empty section, right under the heading's line breaks; appended after the section's last text, before the
    /// line breaks that end it.
    private static func insert(
        _ body: String, in text: String, section: Range<String.Index>, at position: Position,
        spacing: ObsidianURI.Spacing, newline: String
    ) -> String {
        var before = String(text[..<section.lowerBound])
        // A heading on the note's last line, without a line break.
        if before.last?.isNewline != true {
            before += newline
        }
        let content = text[section]
        let after = text[section.upperBound...]
        let leading = content.prefix { $0.isNewline }
        let rest = content[leading.endIndex...]
        let separator = switch spacing {
        case .auto: newline + newline
        case .newline: newline
        case .inline: ""
        }

        if position == .start || rest.isEmpty {
            // An empty section still puts the text on a line of its own.
            let gap = rest.isEmpty && spacing == .inline ? newline : separator
            return before + leading + body + gap + rest + after
        }
        let end = rest.lastIndex { !$0.isNewline }.map(rest.index(after:)) ?? rest.startIndex
        return before + leading + rest[..<end] + separator + body + rest[end...] + after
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
