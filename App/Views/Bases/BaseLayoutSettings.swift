import SwiftUI
import VaultKit

/// The settings of the view on screen, by layout, as in Obsidian's Configure view menu: card size or column width and
/// the cover for cards and kanban boards, and the markers, indentation and separator for lists. A table has none here.
/// Each change goes into the base's YAML.
struct BaseLayoutSettings: View {
    let document: BaseDocument

    var body: some View {
        let kind = document.layoutKind
        if let layout = document.currentView?.layout, kind != .table {
            VStack(alignment: .leading, spacing: 8) {
                Text("\(kind.title) Settings").font(.headline)
                Form {
                    switch kind {
                    case .cards:
                        SettingSlider(title: "Card size", slider: BaseFile.View.Layout.cardSizeSlider, value: layout.cardWidth) {
                            document.setLayout(.cardSize($0))
                        }
                        coverSettings(layout, type: kind.rawValue)
                    case .kanban:
                        SettingSlider(title: "Column width", slider: BaseFile.View.Layout.columnWidthSlider, value: layout.kanbanColumnWidth) {
                            document.setLayout(.columnWidth($0))
                        }
                        coverSettings(layout, type: kind.rawValue)
                    case .list:
                        listSettings(layout)
                    case .table:
                        EmptyView()
                    }
                }
                .formStyle(.columns)
                .controlSize(.small)
            }
        }
    }

    @ViewBuilder private func coverSettings(_ layout: BaseFile.View.Layout, type: String) -> some View {
        Picker("Image property", selection: Binding(get: { layout.image }, set: { document.setLayout(.image($0)) })) {
            Text("None").tag(String?.none)
            Divider()
            // A column the base no longer offers, like a deleted formula, still shows as picked.
            let choices = document.imageChoices
            ForEach(layout.image.map { choices.contains($0) ? choices : [$0] + choices } ?? choices, id: \.self) { key in
                Text(document.base?.title(for: key) ?? key).tag(Optional(key))
            }
        }
        Picker("Image fit", selection: Binding(get: { layout.imageFitsInside }, set: { document.setLayout(.imageFitsInside($0)) })) {
            Text("Cover").tag(false)
            Text("Contain").tag(true)
        }
        SettingSlider(
            title: "Image aspect ratio", slider: BaseFile.View.Layout.imageAspectRatioSlider,
            value: layout.coverAspectRatio(forType: type), format: { String(format: "%.2f", $0) }
        ) {
            document.setLayout(.imageAspectRatio($0))
        }
    }

    @ViewBuilder private func listSettings(_ layout: BaseFile.View.Layout) -> some View {
        Picker("Markers", selection: Binding(get: { layout.markers }, set: { document.setLayout(.markers($0)) })) {
            ForEach(BaseFile.View.Layout.ListMarkers.allCases, id: \.self) { markers in
                Text(markers.rawValue.capitalized).tag(markers)
            }
        }
        Toggle("Indent properties", isOn: Binding(get: { layout.indentsProperties }, set: { document.setLayout(.indentsProperties($0)) }))
            .toggleStyle(.switch)
        // As in Obsidian, the separator has nothing to separate while the properties are indented.
        if !layout.indentsProperties {
            SeparatorField(document: document, view: document.viewIndex, separator: layout.listSeparator)
                .id(document.viewIndex)
        }
    }
}

/// A slider that saves when it's let go, so one drag is one change to the file and one step for Undo. A change made
/// without a drag, from the keyboard or VoiceOver, saves at once.
private struct SettingSlider: View {
    let title: String
    let slider: BaseFile.View.Layout.Slider
    /// The value the file gives, which can lie outside the slider's range. Only a move of the slider writes.
    let value: Double
    var format: (Double) -> String = { String(Int($0)) }
    let save: (Double) -> Void
    @State private var draft: Double?
    @State private var isDragging = false

    var body: some View {
        let shown = draft ?? value
        LabeledContent(title) {
            HStack(spacing: 6) {
                Slider(value: Binding(get: { shown }, set: { set($0) }), in: slider.range) { editing in
                    isDragging = editing
                    if !editing {
                        if let draft, draft != value { save(draft) }
                        draft = nil
                    }
                }
                .labelsHidden()
                .frame(minWidth: 110)
                Text(format(shown))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(width: 34, alignment: .trailing)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityValue(format(shown))
    }

    private func set(_ new: Double) {
        let snapped = slider.snapped(new)
        if isDragging {
            draft = snapped
        } else if snapped != value {
            save(snapped)
        }
    }
}

/// The text between a list line's values. It saves on Return, when it loses the keyboard and when the popover closes.
private struct SeparatorField: View {
    let document: BaseDocument
    /// The view it was opened for. Picking another view closes the popover, and the text typed still goes here.
    let view: Int
    /// What the list uses now: the view's separator, or the comma.
    let separator: String
    @State private var text = ""
    @FocusState private var isEditing: Bool

    var body: some View {
        TextField("Property separator", text: $text)
            .focused($isEditing)
            .onSubmit(save)
            .onChange(of: isEditing) { _, editing in if !editing { save() } }
            .onAppear { text = separator }
            .onChange(of: separator) { _, separator in if !isEditing { text = separator } }
            .onDisappear(perform: save)
    }

    private func save() {
        guard text != separator else { return }
        document.setLayout(.separator(text), inView: view)
    }
}
