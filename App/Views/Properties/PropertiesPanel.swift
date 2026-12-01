import AppKit
import SwiftUI
import VaultKit

/// The note's properties as Obsidian shows them above the text: one row per property, with a control for its
/// type. Each change writes that one property into the frontmatter.
struct PropertiesPanel: View {
    @Bindable var model: PropertiesPanelModel
    @FocusState private var focus: PropertyFocus?
    @Environment(\.typography) private var typography

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let problem = model.properties.problem {
                Label {
                    // Only reading view shows this. The editor shows such YAML as text in the note instead.
                    Text("\(problem) Switch to editing view (View › Editing View, ⌘E) to fix the YAML, which shows there as text.")
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
                }
                .foregroundStyle(.secondary)
            } else {
                ForEach(model.properties.properties, id: \.key) { property in
                    PropertyRow(property: property, model: model, focus: $focus)
                }
                if model.newProperty != nil {
                    NewPropertyRow(model: model, focus: $focus)
                }
                Button {
                    model.addProperty()
                } label: {
                    Label("Add Property", systemImage: "plus")
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .padding(.top, 4)
                .help("Add a property to the note (⌘;)")
            }
            if let problem = model.problem {
                Text(problem)
                    .font(.callout)
                    .foregroundStyle(.red)
                    .padding(.horizontal, 6)
            }
        }
        .font(.system(size: typography.scaled(13)))
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Properties")
        .onChange(of: focus) { model.focusedKey = focus?.key }
        // The Edit menu's property commands would act on a row nobody can see.
        .onDisappear { model.focusedKey = nil }
        .onChange(of: model.focusRequest, initial: true) { takeFocusRequest() }
        .onChange(of: model.properties) { takeFocusRequest() }
    }

    /// Moves the keyboard where the model asked, once the field is there. A property just added shows up only
    /// after the note's text changes.
    private func takeFocusRequest() {
        guard let request = model.focusRequest else { return }
        var target: PropertyFocus? = request
        switch request {
        case .key(let key), .value(let key), .newItem(let key):
            guard model.properties[key] != nil else { return }
        case .row(let key):
            guard model.properties[key] != nil else { return }
            target = model.keyboardFocus(for: key)
        case .newProperty:
            guard model.newProperty != nil else { return }
        }
        model.focusRequest = nil
        guard let target else {
            // A checkbox or a date takes no typing, so the keyboard goes back to the note's text.
            model.leave?()
            return
        }
        // On the next turn, so a row that just appeared has its field.
        Task { focus = target }
    }
}

// MARK: - Rows

private struct PropertyRow: View {
    let property: FrontmatterProperty
    let model: PropertiesPanelModel
    var focus: FocusState<PropertyFocus?>.Binding
    @State private var isHovered = false

    var body: some View {
        let type = model.type(of: property)
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            PropertyKey(key: property.key, type: type, model: model, focus: focus)
                .frame(width: 160, alignment: .leading)
            PropertyValue(property: property, type: type, field: model.field(for: property), model: model, focus: focus)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(isHovered ? Color.primary.opacity(0.05) : .clear, in: .rect(cornerRadius: 6))
        .onHover { isHovered = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(property.key)
    }
}

/// The property's name, with its type's icon. A click opens the menu that changes the type, renames the
/// property or removes it, and so does a right-click.
private struct PropertyKey: View {
    let key: String
    let type: PropertyType
    let model: PropertiesPanelModel
    var focus: FocusState<PropertyFocus?>.Binding
    @State private var draft = ""

    var body: some View {
        if model.renaming == key {
            TextField("Name", text: $draft)
                .textFieldStyle(.plain)
                .focused(focus, equals: .key(key))
                .onAppear {
                    draft = key
                    focus.wrappedValue = .key(key)
                }
                .onSubmit { model.rename(key, to: draft) }
                .onExitCommand { model.renaming = nil }
                .onChange(of: focus.wrappedValue) { old, new in
                    if old == .key(key), new != .key(key), model.renaming == key {
                        model.rename(key, to: draft, takesFocus: false)
                    }
                }
                .accessibilityLabel("Name of the property \(key)")
        } else {
            Menu {
                PropertyMenu(key: key, type: type, model: model)
            } label: {
                Label(key, systemImage: PropertySymbol.name(for: type))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .foregroundStyle(.secondary)
            .help("\(type.title) property. Click to change its type, rename it or remove it.")
            .accessibilityLabel("\(key), \(type.title)")
            .contextMenu { PropertyMenu(key: key, type: type, model: model) }
        }
    }
}

private struct PropertyMenu: View {
    let key: String
    let type: PropertyType
    let model: PropertiesPanelModel

    var body: some View {
        if let fixed = PropertyType.fixed(forKey: key) {
            Text("Obsidian keeps “\(key)” as \(fixed.title)")
        } else {
            Picker("Property Type", selection: Binding(get: { type }, set: { model.setType($0, of: key) })) {
                ForEach(PropertyType.choices, id: \.self) { choice in
                    Label(choice.title, systemImage: PropertySymbol.name(for: choice)).tag(choice)
                }
            }
            .pickerStyle(.inline)
        }
        Divider()
        Button("Rename Property…") { model.renaming = key }
        Button("Remove Property", role: .destructive) { model.remove(key) }
    }
}

private struct NewPropertyRow: View {
    @Bindable var model: PropertiesPanelModel
    var focus: FocusState<PropertyFocus?>.Binding

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: PropertySymbol.name(for: .text))
                .foregroundStyle(.secondary)
            TextField("Property name", text: Binding(get: { model.newProperty ?? "" }, set: { model.newProperty = $0 }))
                .textFieldStyle(.plain)
                .focused(focus, equals: .newProperty)
                .textInputSuggestions(model.nameSuggestions, id: \.self) { name in
                    Label(name, systemImage: PropertySymbol.name(for: model.settings.type(forKey: name)))
                        .textInputCompletion(name)
                }
                .onSubmit { model.commitNewProperty() }
                .onExitCommand { model.cancelNewProperty() }
                .onChange(of: focus.wrappedValue) { old, new in
                    if old == .newProperty, new != .newProperty { model.commitNewProperty(takesFocus: false) }
                }
                .accessibilityLabel("Name of the new property")
                .help("Type a name, or pick one other notes use")
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
    }
}

/// SF Symbols for Obsidian's property type icons.
enum PropertySymbol {
    static func name(for type: PropertyType) -> String {
        switch type {
        case .text: "text.alignleft"
        case .list: "list.bullet"
        case .tags: "tag"
        case .number: "number"
        case .checkbox: "checkmark.square"
        case .date: "calendar"
        case .dateTime: "clock"
        }
    }
}
