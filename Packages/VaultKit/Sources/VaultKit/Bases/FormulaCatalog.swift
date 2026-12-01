import Foundation

/// The functions, methods and fields a formula can use, as `RowEvaluation` runs them, with a line on what
/// each one gives. The formula editor suggests them as you type.
public struct FormulaCatalog: Sendable {
    public struct Entry: Equatable, Sendable {
        /// The values a method or field works on.
        public enum Receiver: Sendable {
            case any, string, number, list, date, duration, file, link, object, regex
        }

        public let name: String
        /// How it's called, like `round(digits)`, or just the name for a field.
        public let signature: String
        public let summary: String
        /// Empty for a function.
        public let receivers: [Receiver]
        /// What a function gives, when that doesn't depend on its arguments.
        public let returns: Receiver?

        /// A field is read, like `length`. Functions and methods are called.
        public var isField: Bool { !signature.hasSuffix(")") }

        /// What goes in the formula: `name()` for a call without arguments, so the caret ends up after
        /// it, and `name(` for one that takes some.
        public var insertion: String {
            if isField { return name }
            return signature.hasSuffix("()") ? name + "()" : name + "("
        }

        init(_ signature: String, _ summary: String, on receivers: [Receiver] = [], returns: Receiver? = nil) {
            name = String(signature.prefix { $0 != "(" })
            self.signature = signature
            self.summary = summary
            self.receivers = receivers
            self.returns = returns
        }
    }

    public let functions: [Entry]
    /// Methods and fields of values, like `lower()` and `length`.
    public let members: [Entry]
    /// What `file.` reads, like `file.name`. File methods are in `members`.
    public let fileFields: [Entry]

    public static let standard = FormulaCatalog(
        functions: [
            Entry("if(condition, then, else)", "The second value when the condition is true, otherwise the third"),
            Entry("today()", "Today's date", returns: .date),
            Entry("now()", "The date and time now", returns: .date),
            Entry("date(text)", "The date a text like 2026-11-30, 2026-11-30T14:30 or 20261130 names, or nothing if it names none", returns: .date),
            Entry("duration(text)", "A length of time, like \"1 week\" or \"3d\"", returns: .duration),
            Entry("number(value)", "The value as a number. Empty text is 0, and a date gives its milliseconds", returns: .number),
            Entry("min(numbers…)", "The smallest of the numbers", returns: .number),
            Entry("max(numbers…)", "The largest of the numbers", returns: .number),
            Entry("list(value)", "The value as a list", returns: .list),
            Entry("link(path, display)", "A link to the note or file at the path, or a URL for a web address, showing the display text or icon if given"),
            Entry("file(path)", "The file a path or link names, from the row's note", returns: .file),
            Entry("random()", "A random number from 0 up to 1, the same for a note until the view loads again", returns: .number),
            Entry("html(text)", "Shows the text as HTML"),
            Entry("escapeHTML(text)", "The text with <, >, & and quotes escaped, to show as written inside html()", returns: .string),
            Entry("image(path)", "An image from a file, a path, a link or a web address"),
            Entry("icon(name)", "An icon, by its Lucide name, like \"arrow-right\""),
        ],
        members: [
            Entry("isEmpty()", "Whether the value is empty or missing", on: [.any]),
            Entry("isTruthy()", "Whether the value counts as true", on: [.any]),
            Entry("isType(type)", "Whether the value is of a type, like \"string\" or \"number\"", on: [.any]),
            Entry("toString()", "The value as text", on: [.any]),

            Entry("contains(value)", "Whether the text or list has the value", on: [.string, .list]),
            Entry("containsAll(values…)", "Whether the text or list has every value", on: [.string, .list]),
            Entry("containsAny(values…)", "Whether the text or list has any of the values", on: [.string, .list]),
            Entry("length", "How many characters or items", on: [.string, .list]),
            Entry("reverse()", "The characters or items in reverse order", on: [.string, .list]),
            Entry("slice(start, end)", "The part from start up to end. Negative positions count from the end", on: [.string, .list]),

            Entry("startsWith(text)", "Whether the text starts with this one", on: [.string]),
            Entry("endsWith(text)", "Whether the text ends with this one", on: [.string]),
            Entry("lower()", "The text in lowercase", on: [.string]),
            Entry("title()", "The text with the first letter of each word in uppercase", on: [.string]),
            Entry("trim()", "The text without spaces at either end", on: [.string]),
            Entry("repeat(count)", "The text repeated that many times", on: [.string]),
            Entry("replace(pattern, replacement)", "Replaces every match of a text, or the first match of a regex unless it has /…/g", on: [.string]),
            Entry("replaceAll(pattern, replacement)", "Replaces every match", on: [.string]),
            Entry("split(separator, limit)", "The parts of the text between separators, as a list", on: [.string]),

            Entry("abs()", "The number without its sign", on: [.number]),
            Entry("ceil()", "The number rounded up", on: [.number]),
            Entry("floor()", "The number rounded down", on: [.number]),
            Entry("round(digits)", "The number rounded, to that many decimal places if given", on: [.number]),
            Entry("toFixed(digits)", "The number as text with that many decimal places", on: [.number]),

            Entry("join(separator)", "The items as text, with the separator between them", on: [.list]),
            Entry("sort()", "The items in ascending order", on: [.list]),
            Entry("unique()", "The items without repeats", on: [.list]),
            Entry("flat()", "The items, with lists inside the list spread out", on: [.list]),
            Entry("sum()", "The total of the numbers in the list", on: [.list]),
            Entry("mean()", "The average of the numbers in the list", on: [.list]),
            Entry("earliest()", "The earliest date in the list", on: [.list]),
            Entry("latest()", "The latest date in the list", on: [.list]),
            Entry("map(expression)", "Each item changed by the expression, which reads value and index", on: [.list]),
            Entry("filter(expression)", "The items the expression is true for. It reads value and index", on: [.list]),
            Entry("reduce(expression, initial)", "The items combined into one value, which the expression reads as acc", on: [.list]),

            Entry("date()", "The date without its time", on: [.date]),
            Entry("time()", "The time as HH:mm:ss", on: [.date]),
            Entry("format(format)", "The date as text, like format(\"YYYY-MM-DD\")", on: [.date]),
            Entry("relative()", "How long ago or from now, in words", on: [.date]),
            Entry("year", "The date's year", on: [.date]),
            Entry("month", "The date's month, from 1 to 12", on: [.date]),
            Entry("day", "The date's day of the month", on: [.date]),
            Entry("hour", "The date's hour", on: [.date]),
            Entry("minute", "The date's minute", on: [.date]),
            Entry("second", "The date's second", on: [.date]),
            Entry("millisecond", "The date's millisecond", on: [.date]),
            Entry("timestamp", "Milliseconds since 1 January 1970", on: [.date]),

            Entry("years", "The whole duration in years, so (today() - birthday).years.floor() is an age", on: [.duration]),
            Entry("months", "The whole duration in months", on: [.duration]),
            Entry("weeks", "The whole duration in weeks", on: [.duration]),
            Entry("days", "The whole duration in days, like 1.5", on: [.duration]),
            Entry("hours", "The whole duration in hours", on: [.duration]),
            Entry("minutes", "The whole duration in minutes", on: [.duration]),
            Entry("seconds", "The whole duration in seconds", on: [.duration]),
            Entry("milliseconds", "The whole duration in milliseconds", on: [.duration]),

            Entry("hasTag(tags…)", "Whether the note has one of the tags, nested tags included", on: [.file]),
            Entry("inFolder(folder)", "Whether the file is in the folder or one inside it", on: [.file]),
            Entry("hasProperty(name)", "Whether the note has the property", on: [.file]),
            Entry("hasLink(file)", "Whether the note links to or embeds the file", on: [.file]),
            Entry("asLink(display)", "A link to the file, showing the display text if given", on: [.file]),

            Entry("asFile()", "The file the link points to", on: [.link]),
            Entry("linksTo(file)", "Whether the linked note links to the file", on: [.link]),

            Entry("keys()", "The object's keys, sorted", on: [.object]),
            Entry("values()", "The object's values, in the order of its keys", on: [.object]),

            Entry("matches(text)", "Whether the regular expression matches the text", on: [.regex]),
        ],
        fileFields: [
            Entry("name", "The file's name with its extension", on: [.file]),
            Entry("basename", "The file's name without its extension", on: [.file]),
            Entry("path", "The path from the vault's folder", on: [.file]),
            Entry("folder", "The folder the file is in", on: [.file]),
            Entry("ext", "The file's extension, like md", on: [.file]),
            Entry("size", "The file's size in bytes", on: [.file]),
            Entry("ctime", "When the file was created", on: [.file]),
            Entry("mtime", "When the file last changed", on: [.file]),
            Entry("tags", "The note's tags, with their #. Tags in code don't count", on: [.file]),
            Entry("links", "The note's links, in its text and properties. Embeds and links in code don't count", on: [.file]),
            Entry("embeds", "The files the note embeds", on: [.file]),
            Entry("backlinks", "The files that link to or embed this one", on: [.file]),
            Entry("properties", "The note's properties", on: [.file]),
            Entry("file", "The file itself", on: [.file]),
        ]
    )
}
