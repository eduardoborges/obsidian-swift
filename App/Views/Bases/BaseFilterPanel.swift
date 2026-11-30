import SwiftUI
import VaultKit

/// The base's filters, which every view applies, over the view's own, so both show at once: groups of
/// conditions that need all, any or none of their items. A condition is a property, an operator and a value,
/// or, for anything else, its expression, checked as you type.
struct BaseFilterPanel: View {
    let document: BaseDocument

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                section(.allViews) {
                    Text("All Views").font(.headline)
                }
                Divider()
                section(.view(document.viewIndex)) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("This View").font(.headline)
                        Text(document.shownViewName ?? "").foregroundStyle(.secondary)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
        }
        .frame(maxHeight: 520)
        .fixedSize(horizontal: false, vertical: true)
        .frame(width: 560, alignment: .leading)
    }

    private func section<Header: View>(_ scope: BaseFilterScope, @ViewBuilder header: () -> Header) -> some View {
        let filters = document.filters(scope)
        return VStack(alignment: .leading, spacing: 6) {
            header()
            if case .unreadable(let text)? = filters {
                // Nothing can go into filters of another shape, so they can only be removed or edited in the source.
                HStack {
                    Label(text, systemImage: "exclamationmark.triangle")
                        .font(.body.monospaced())
                        .foregroundStyle(.secondary)
                        .help("These filters aren't a condition or a group. Edit them in the source (⇧⌘E).")
                    Spacer()
                    RemoveFilterButton(path: [0], scope: scope, document: document)
                }
            } else {
                FilterGroupEditor(conjunction: conjunction(of: filters), items: items(of: filters), path: [], scope: scope, document: document)
            }
        }
    }

    /// A filter written as one expression shows as the only condition of an All group.
    private func conjunction(of filters: BaseFilterItem?) -> BaseFilterConjunction {
        if case .group(let conjunction, _)? = filters { return conjunction }
        return .and
    }

    private func items(of filters: BaseFilterItem?) -> [BaseFilterItem] {
        switch filters {
        case .group(_, let items)?: items
        case .condition(let expression)?: [.condition(expression)]
        case .unreadable?, nil: []
        }
    }
}

private struct FilterGroupEditor: View {
    let conjunction: BaseFilterConjunction
    let items: [BaseFilterItem]
    /// Item indexes from the top group to this one.
    let path: [Int]
    let scope: BaseFilterScope
    let document: BaseDocument

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Picker("Conjunction", selection: Binding(
                    get: { conjunction },
                    set: { document.setConjunction($0, ofGroup: path, scope: scope) }
                )) {
                    Text("All of the following are true").tag(BaseFilterConjunction.and)
                    Text("Any of the following are true").tag(BaseFilterConjunction.or)
                    Text("None of the following are true").tag(BaseFilterConjunction.not)
                }
                .labelsHidden()
                .fixedSize()
                .disabled(items.isEmpty && path.isEmpty)
                Spacer()
                if !path.isEmpty {
                    Button("Remove Group", systemImage: "trash") { document.removeFilter(at: path, scope: scope) }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .help("Remove this filter group")
                }
            }
            if items.isEmpty {
                Text(emptyText)
                    .foregroundStyle(.secondary)
            }
            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                switch item {
                case .condition(let expression):
                    FilterConditionRow(expression: expression, path: path + [index], scope: scope, document: document)
                        .id(expression)
                case .group(let conjunction, let items):
                    FilterGroupEditor(conjunction: conjunction, items: items, path: path + [index], scope: scope, document: document)
                        .padding(10)
                        .background(.quaternary.opacity(0.4), in: .rect(cornerRadius: 8))
                case .unreadable(let text):
                    HStack {
                        Label(text, systemImage: "exclamationmark.triangle")
                            .font(.body.monospaced())
                            .foregroundStyle(.secondary)
                            .help("This filter isn't a condition or a group. Edit it in the source (⇧⌘E).")
                        Spacer()
                        RemoveFilterButton(path: path + [index], scope: scope, document: document)
                    }
                }
            }
            HStack {
                Button("Add Filter", systemImage: "plus") {
                    document.addFilter(BaseFilterCondition(property: "file.name", op: .contains, value: .text("")).expression, toGroup: path, scope: scope)
                }
                Button("Add Filter Group", systemImage: "plus.rectangle.on.rectangle") {
                    document.addFilterGroup(toGroup: path, scope: scope)
                }
            }
            .buttonStyle(.borderless)
        }
    }

    private var emptyText: String {
        guard path.isEmpty else { return "This group is empty." }
        return scope == .allViews ? "No filters apply to every view." : "This view adds no filters of its own."
    }
}

/// One condition as a property, an operator and a value, or as its expression when it isn't that simple or
/// when the code button asks for it.
private struct FilterConditionRow: View {
    let expression: String
    let path: [Int]
    let scope: BaseFilterScope
    let document: BaseDocument

    @State private var showsExpression = false
    @State private var draft = ""
    @State private var value = ""
    /// The date picked and not saved yet. Each save redraws the row, which would take the keyboard away from
    /// the picker mid-date, so it saves when the picker loses the keyboard.
    @State private var pickedDate: Date?
    /// Why the typed value wasn't saved.
    @State private var valueProblem: String?
    @FocusState private var focus: Field?

    private enum Field: Hashable {
        case value, expression
    }

    var body: some View {
        let condition = BaseFilterCondition(parsing: expression)
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if let condition, !showsExpression {
                    fields(condition)
                } else {
                    expressionField
                }
                Spacer(minLength: 0)
                Button("Edit as Formula", systemImage: "chevron.left.forwardslash.chevron.right") {
                    showsExpression.toggle()
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .foregroundStyle(showsExpression || condition == nil ? Color.accentColor : .secondary)
                .disabled(condition == nil)
                .help(condition == nil ? "This filter only fits a formula" : "Edit the filter as a formula")
                RemoveFilterButton(path: path, scope: scope, document: document)
            }
            if let valueProblem, !showsExpression {
                Label(valueProblem, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.red)
            }
        }
        .onAppear {
            draft = expression
            value = condition?.value?.editingText ?? ""
        }
        .onChange(of: focus) { previous, _ in
            if previous == .value, let condition { saveValue(condition) }
        }
        // Closing the popover takes the keyboard away without a focus change.
        .onDisappear {
            if let condition, condition.op.takesValue { saveValue(condition) }
        }
    }

    @ViewBuilder
    private func fields(_ condition: BaseFilterCondition) -> some View {
        let type = document.propertyType(of: condition.property)
        let title = document.base?.title(for: condition.property) ?? condition.property
        Menu(title) {
            ForEach(document.columnChoices, id: \.self) { key in
                Button(document.base?.title(for: key) ?? key) {
                    var changed = condition
                    changed.property = key
                    let operators = BaseFilterCondition.Operator.choices(for: key, type: document.propertyType(of: key))
                    if !operators.contains(changed.op) { changed.op = operators[0] }
                    changed.value = changed.op.takesValue ? (changed.value ?? .text("")).converted(to: valueType(of: changed)) : nil
                    save(changed)
                }
            }
        }
        .menuStyle(.borderlessButton)
        .frame(maxWidth: 150, alignment: .leading)
        .accessibilityLabel("Property")
        .accessibilityValue(title)
        Picker("Operator", selection: Binding(
            get: { condition.op },
            set: { op in
                var changed = condition
                changed.op = op
                changed.value = op.takesValue ? (condition.value ?? .text("")).converted(to: valueType(of: changed)) : nil
                save(changed)
            }
        )) {
            ForEach(operators(for: condition, type: type), id: \.self) { op in
                Text(Self.label(op, type: type)).tag(op)
            }
        }
        .labelsHidden()
        .fixedSize()
        if condition.op.takesValue {
            valueField(condition)
        }
    }

    /// A checkbox's value is picked, a date's comes from a date picker, and anything else is typed.
    @ViewBuilder
    private func valueField(_ condition: BaseFilterCondition) -> some View {
        let type = valueType(of: condition)
        if type == .checkbox {
            Picker("Value", selection: Binding(
                get: { condition.value == .boolean(true) },
                set: { isChecked in
                    var changed = condition
                    changed.value = .boolean(isChecked)
                    save(changed)
                }
            )) {
                Text("checked").tag(true)
                Text("unchecked").tag(false)
            }
            .labelsHidden()
            .fixedSize()
        } else if type == .date || type == .dateTime, let date = condition.value?.date {
            DatePicker(
                "Value", selection: Binding(get: { pickedDate ?? date }, set: { pickedDate = $0 }),
                displayedComponents: type == .dateTime ? [.date, .hourAndMinute] : .date
            )
            .labelsHidden()
            .fixedSize()
            .focused($focus, equals: .value)
        } else {
            TextField("Value", text: $value, prompt: Text(type == .date || type == .dateTime ? "YYYY-MM-DD" : "Value"))
                .focused($focus, equals: .value)
                .frame(minWidth: 100)
                .onSubmit { saveValue(condition) }
        }
    }

    /// The type the condition's value has: the property's, except for the file functions, which take text.
    private func valueType(of condition: BaseFilterCondition) -> PropertyType? {
        switch condition.op {
        case .inFolder, .hasTag, .hasLink, .contains, .notContains, .startsWith, .endsWith: .text
        default: document.propertyType(of: condition.property)
        }
    }

    private var expressionField: some View {
        VStack(alignment: .leading, spacing: 4) {
            FormulaExpressionField(
                text: $draft, prompt: "status == \"done\"", focus: $focus, focusValue: .expression,
                suggestions: { document.expressionSuggestions(for: $0) },
                onSubmit: saveExpression
            )
            if let problem = FormulaPreview.problem(in: draft) {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.red)
            }
        }
        .onChange(of: focus) { previous, _ in
            if previous == .expression { saveExpression() }
        }
    }

    /// The operators for the property, with the one written kept even when its type has others.
    private func operators(for condition: BaseFilterCondition, type: PropertyType?) -> [BaseFilterCondition.Operator] {
        let choices = BaseFilterCondition.Operator.choices(for: condition.property, type: type)
        return choices.contains(condition.op) ? choices : choices + [condition.op]
    }

    /// Saves the date picked or the text typed. Text that doesn't fit the property's type stays in the field,
    /// unsaved, and the line under the row says why.
    private func saveValue(_ condition: BaseFilterCondition) {
        var changed = condition
        let type = valueType(of: changed)
        if let pickedDate {
            changed.value = .date(pickedDate, withTime: type == .dateTime)
        } else if type == .checkbox || ((type == .date || type == .dateTime) && condition.value?.date != nil) {
            return
        } else if value == condition.value?.editingText ?? "" {
            // The text is as loaded. Saving it would still rewrite `paginas == "12"` as `paginas == 12`.
            valueProblem = nil
            return
        } else if let typed = BaseFilterCondition.Value(typed: value, for: type) {
            changed.value = typed
        } else {
            valueProblem = switch type {
            case .number: "Type a number."
            default: "Type a date, like 2026-03-01."
            }
            return
        }
        valueProblem = nil
        save(changed)
    }

    private func save(_ condition: BaseFilterCondition) {
        guard condition.expression != expression else { return }
        document.setFilter(condition.expression, at: path, scope: scope, replacing: expression)
    }

    private func saveExpression() {
        let source = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !source.isEmpty, source != expression, FormulaPreview.problem(in: source) == nil else { return }
        document.setFilter(source, at: path, scope: scope, replacing: expression)
    }

    static func label(_ op: BaseFilterCondition.Operator, type: PropertyType?) -> String {
        let isDate = type == .date || type == .dateTime
        switch op {
        case .equals: return isDate ? "is on" : "is"
        case .notEquals: return isDate ? "is not on" : "is not"
        case .contains: return "contains"
        case .notContains: return "does not contain"
        case .startsWith: return "starts with"
        case .endsWith: return "ends with"
        case .lessThan: return isDate ? "is before" : "<"
        case .lessThanOrEqual: return isDate ? "is on or before" : "≤"
        case .greaterThan: return isDate ? "is after" : ">"
        case .greaterThanOrEqual: return isDate ? "is on or after" : "≥"
        case .isEmpty: return "is empty"
        case .isNotEmpty: return "is not empty"
        case .inFolder: return "is in folder"
        case .hasTag: return "has tag"
        case .hasLink: return "links to"
        }
    }
}

private struct RemoveFilterButton: View {
    let path: [Int]
    let scope: BaseFilterScope
    let document: BaseDocument

    var body: some View {
        Button("Remove Filter", systemImage: "xmark") { document.removeFilter(at: path, scope: scope) }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .help("Remove this filter")
    }
}
