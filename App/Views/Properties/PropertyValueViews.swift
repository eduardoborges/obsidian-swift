import AppKit
import SwiftUI
import VaultKit

extension EnvironmentValues {
    /// Reading view's find bar matches in each property, by its name: the ranges in each text it shows, as
    /// `PropertyField.shownTexts` lists them.
    @Entry var propertyFindRanges: [String: [[FindRange]]] = [:]
}

/// The control for one property's value, as its type has it.
struct PropertyValue: View {
    let property: FrontmatterProperty
    let type: PropertyType
    let field: PropertyField
    let model: PropertiesPanelModel
    var focus: FocusState<PropertyFocus?>.Binding
    @Environment(\.propertyFindRanges) private var findRanges

    private var key: String { property.key }

    /// The find bar's matches in each text the value shows.
    private var found: [[FindRange]] { findRanges[key] ?? [] }

    var body: some View {
        switch field {
        case .text(let text):
            LinkTextField(text: text, model: model, key: key, focus: focus, findRanges: found.first ?? []) {
                model.set(key, text: $0, as: .text)
            }
        case .list(let items):
            // Obsidian's aliases field suggests nothing.
            PillList(key: key, items: items, isTags: false, model: model, focus: focus, suggests: key != "aliases", findRanges: found)
        case .tags(let tags):
            PillList(key: key, items: tags.map(BaseValue.string), isTags: true, model: model, focus: focus, findRanges: found)
        case .number(let number):
            DraftTextField(
                text: number.map { BaseValue.number($0).editingText } ?? "", prompt: "Empty", key: key, model: model, focus: focus
            ) { model.set(key, text: $0, as: .number) }
        case .checkbox(let isOn):
            Toggle(isOn: Binding(get: { isOn }, set: { model.set(key, to: .bool($0)) })) {
                Text(key)
            }
            .toggleStyle(.checkbox)
            .labelsHidden()
            .focused(focus, equals: .value(key))
        case .date(let date), .dateTime(let date):
            DateValue(key: key, type: type, date: date, model: model, focus: focus)
        case .nested(let summary):
            HStack(spacing: 6) {
                Image(systemName: "curlybraces")
                Text(summary.isEmpty ? "Nested properties" : summary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .foregroundStyle(.secondary)
            .help("Nested properties can only be edited in the Markdown source: in editing view, choose View › Show Markdown Source.")
            .accessibilityLabel("Nested properties, edit them in the Markdown source")
        case .mismatch(let text):
            HStack(spacing: 6) {
                // Before the field, which takes the rest of the row, so the icon sits next to the value.
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.yellow)
                    .help("This value isn't a \(type.title.lowercased()), the type of “\(key)”. Type one to replace it.")
                    .accessibilityLabel("Not a \(type.title.lowercased())")
                DraftTextField(text: text, prompt: "Empty", key: key, model: model, focus: focus, findRanges: found.first ?? []) {
                    model.set(key, text: $0, as: type)
                }
            }
        }
    }
}

// MARK: - Text

/// A field that keeps what you type until Return, or until it loses the keyboard, and only then writes it. Esc
/// puts the value back. The arrow keys move between rows, and ⌥↓ goes to the note's text. See `FieldDraft` for
/// what it does when the note changes while it has the keyboard.
struct DraftTextField: View {
    let text: String
    let prompt: String
    let key: String
    let model: PropertiesPanelModel
    var focus: FocusState<PropertyFocus?>.Binding
    var focusValue: PropertyFocus?
    /// Draws the text in this style, as when a link shows over the field.
    var textStyle: AnyShapeStyle = AnyShapeStyle(.primary)
    /// Link suggestions once the text starts with `[[`, for a text property.
    var suggestions: PropertySuggestionField.Kind?
    /// Reading view's find bar matches in the text.
    var findRanges: [FindRange] = []
    let commit: (String) -> Void
    @State private var draft = FieldDraft("")

    private var target: PropertyFocus { focusValue ?? .value(key) }

    var body: some View {
        // A field can't mark its text, so while the field doesn't have the keyboard, the text shows over it.
        let showsMatches = !findRanges.isEmpty && focus.wrappedValue != target
        TextField(prompt, text: Binding(get: { draft.text }, set: { draft.edit($0) }), prompt: Text(prompt))
            .textFieldStyle(.plain)
            .foregroundStyle(showsMatches ? AnyShapeStyle(.clear) : textStyle)
            .overlay(alignment: .leading) {
                if showsMatches {
                    Text(AttributedString(text), marking: findRanges)
                        .lineLimit(1)
                        .findRings(true)
                        .padding(.leading, Self.textInset)
                        .allowsHitTesting(false)
                }
            }
            .focused(focus, equals: target)
            .propertySuggestions(suggestions, key: key, text: draft.text, isFocused: focus.wrappedValue == target, model: model) { value in
                draft.edit(value)
                save()
            }
            .onAppear { draft = FieldDraft(text) }
            .onChange(of: text) { draft.valueChanged(to: text) }
            .onSubmit(save)
            .onExitCommand { draft.revert() }
            .onChange(of: focus.wrappedValue) { old, new in
                if old == target, new != target { save() }
            }
            .onKeyPress(.upArrow) {
                model.suggester?.handle(.up, inFieldOf: key) == true ? .handled : move(below: false)
            }
            .onKeyPress(.downArrow, phases: .down) { press in
                if model.suggester?.handle(.down, inFieldOf: key) == true {
                    return .handled
                }
                if press.modifiers.contains(.option), let leave = model.leave {
                    save()
                    leave()
                    return .handled
                }
                return move(below: true)
            }
            .accessibilityLabel(key)
    }

    /// Where a plain field starts drawing its text.
    private static let textInset: CGFloat = 0

    private func save() {
        if let typed = draft.commit() {
            commit(typed)
        }
    }

    private func move(below: Bool) -> KeyPress.Result {
        guard let next = model.neighbor(of: key, below: below) else { return .ignored }
        focus.wrappedValue = next
        return .handled
    }
}

/// A text value. One that is a whole `[[link]]` or web address shows as a link to follow until the field takes
/// the keyboard, by a click next to the link or by Tab.
private struct LinkTextField: View {
    let text: String
    let model: PropertiesPanelModel
    let key: String
    var focus: FocusState<PropertyFocus?>.Binding
    var findRanges: [FindRange] = []
    let commit: (String) -> Void

    var body: some View {
        let link = PropertyField.link(in: text)
        let address = PropertyField.webAddress(in: text)
        let showsLink = (link != nil || address != nil) && focus.wrappedValue != .value(key)
        DraftTextField(
            text: text, prompt: "Empty", key: key, model: model, focus: focus,
            textStyle: showsLink ? AnyShapeStyle(.clear) : AnyShapeStyle(.primary), suggestions: .links,
            findRanges: showsLink ? [] : findRanges, commit: commit
        )
        .overlay(alignment: .leading) {
            if showsLink {
                if let link {
                    LinkPill(link: link, model: model, findRanges: findRanges)
                } else if let address {
                    Button {
                        // An `obsidian://` link runs in the app, like one in the note's text.
                        if let link = NoteLink(url: address) {
                            model.follow(link)
                        } else {
                            NSWorkspace.shared.open(address)
                        }
                    } label: {
                        Text(AttributedString(text), marking: findRanges)
                            .findRings(!findRanges.isEmpty)
                    }
                        .buttonStyle(.link)
                        .lineLimit(1)
                        .help(NoteLink(url: address) == nil ? "Open \(text) in the browser" : "Run this link in Obsidian Swift")
                }
            }
        }
    }
}

/// A link in a property, which opens its note through the same path as a click in the note.
private struct LinkPill: View {
    let link: WikiLink
    let model: PropertiesPanelModel
    var findRanges: [FindRange] = []

    var body: some View {
        let resolves = model.resolves(link)
        Button {
            model.follow(link)
        } label: {
            Text(AttributedString(Self.title(of: link)), marking: findRanges)
                .findRings(!findRanges.isEmpty)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .buttonStyle(.link)
        .opacity(resolves ? 1 : 0.55)
        .help(resolves ? "Open “\(link.target)”" : "Create “\(link.target)”, which doesn't exist yet")
        .accessibilityLabel(resolves ? "Link to \(Self.title(of: link))" : "Link to \(Self.title(of: link)), not created yet")
    }

    static func title(of link: WikiLink) -> String {
        PropertyField.title(of: link)
    }
}

// MARK: - Lists

/// The items as removable pills, then a field that adds one more. Each change writes only the item it adds or
/// removes, so the others stay as the note writes them.
private struct PillList: View {
    let key: String
    let items: [BaseValue]
    let isTags: Bool
    let model: PropertiesPanelModel
    var focus: FocusState<PropertyFocus?>.Binding
    /// Suggests tags for the tags property, and links once an item starts with `[[` for a list.
    var suggests = true
    /// Reading view's find bar matches in each item.
    var findRanges: [[FindRange]] = []
    @State private var draft = ""

    var body: some View {
        FlowLayout(spacing: 4) {
            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                pill(item, at: index)
            }
            TextField(isTags ? "Add tag" : "Add item", text: $draft)
                .textFieldStyle(.plain)
                .frame(minWidth: 70)
                .focused(focus, equals: .newItem(key))
                .propertySuggestions(
                    suggests ? (isTags ? .tags : .links) : nil, key: key, text: draft, isFocused: focus.wrappedValue == .newItem(key),
                    items: isTags ? items.map(\.editingText) : [], model: model
                ) { value in
                    draft = ""
                    model.addItem(value, to: key)
                }
                .onSubmit(add)
                .onExitCommand { draft = "" }
                .onKeyPress(.upArrow) {
                    model.suggester?.handle(.up, inFieldOf: key) == true ? .handled : move(below: false)
                }
                .onKeyPress(.downArrow, phases: .down) { press in
                    if model.suggester?.handle(.down, inFieldOf: key) == true {
                        return .handled
                    }
                    if press.modifiers.contains(.option), let leave = model.leave {
                        leave()
                        return .handled
                    }
                    return move(below: true)
                }
                .onChange(of: focus.wrappedValue) { old, new in
                    if old == .newItem(key), new != .newItem(key) { add() }
                }
                .accessibilityLabel(isTags ? "Add a tag to \(key)" : "Add an item to \(key)")
        }
    }

    private func pill(_ value: BaseValue, at index: Int) -> some View {
        let text = value.editingText
        // A tag item may be written with its `#`, as in `- "#idea"`, which shows as `#idea` all the same.
        let title = isTags && !text.hasPrefix("#") ? "#" + text : text
        let found = findRanges.indices.contains(index) ? findRanges[index] : []
        return HStack(spacing: 3) {
            if !isTags, let link = PropertyField.link(in: text) {
                LinkPill(link: link, model: model, findRanges: found)
            } else {
                Text(AttributedString(title), marking: found)
                    .findRings(!found.isEmpty)
                    .lineLimit(1)
            }
            Button {
                model.removeItem(at: index, from: key)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 8, weight: .bold))
            }
            .buttonStyle(.borderless)
            .help("Remove \(title)")
            .accessibilityLabel("Remove \(isTags ? "tag " : "")\(text)")
        }
        .foregroundStyle(isTags ? AnyShapeStyle(.purple) : AnyShapeStyle(.primary))
        .padding(.horizontal, 7)
        .padding(.vertical, 1)
        .background(isTags ? AnyShapeStyle(.purple.opacity(0.12)) : AnyShapeStyle(.quaternary), in: .capsule)
    }

    private func add() {
        var item = draft.trimmingCharacters(in: .whitespaces)
        if isTags, item.hasPrefix("#") { item.removeFirst() }
        draft = ""
        guard !item.isEmpty else { return }
        model.addItem(item, to: key)
    }

    private func move(below: Bool) -> KeyPress.Result {
        guard let next = model.neighbor(of: key, below: below) else { return .ignored }
        focus.wrappedValue = next
        return .handled
    }
}

/// Lays its views out in rows, wrapping to the next row when one is full, like words in a line of text.
private struct FlowLayout: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = rows(fitting: proposal.width ?? .infinity, subviews)
        let width = rows.map(\.width).max() ?? 0
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(fitting: bounds.width, subviews) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func rows(fitting width: CGFloat, _ subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var row = Row()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let needed = row.indices.isEmpty ? size.width : row.width + spacing + size.width
            if needed > width, !row.indices.isEmpty {
                rows.append(row)
                row = Row()
            }
            row.width = row.indices.isEmpty ? size.width : row.width + spacing + size.width
            row.height = max(row.height, size.height)
            row.indices.append(index)
        }
        if !row.indices.isEmpty { rows.append(row) }
        return rows
    }
}

// MARK: - Dates

private struct DateValue: View {
    let key: String
    let type: PropertyType
    let date: Date?
    let model: PropertiesPanelModel
    var focus: FocusState<PropertyFocus?>.Binding

    var body: some View {
        if let date {
            HStack(spacing: 6) {
                DatePicker(
                    key,
                    selection: Binding(get: { date }, set: { model.set(key, to: type.value(for: $0)) }),
                    displayedComponents: type == .dateTime ? [.date, .hourAndMinute] : [.date]
                )
                .labelsHidden()
                .datePickerStyle(.compact)
                .focused(focus, equals: .value(key))
                Button {
                    model.set(key, to: .null)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.tertiary)
                .help(type == .dateTime ? "Clear the date and time" : "Clear the date")
                .accessibilityLabel("Clear \(key)")
            }
        } else {
            Button(type == .dateTime ? "Set Date and Time" : "Set Date") {
                model.set(key, to: type.value(for: Date()))
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .focused(focus, equals: .value(key))
            .help(type == .dateTime ? "Set it to now" : "Set it to today")
        }
    }
}
