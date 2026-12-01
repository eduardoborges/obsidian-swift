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
                        SettingSlider(document: document, title: "Card size", slider: BaseFile.View.Layout.cardSizeSlider, value: layout.cardWidth) {
                            .cardSize($0)
                        }
                        coverSettings(layout, type: kind.rawValue)
                    case .kanban:
                        SettingSlider(document: document, title: "Column width", slider: BaseFile.View.Layout.columnWidthSlider, value: layout.kanbanColumnWidth) {
                            .columnWidth($0)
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
            document: document, title: "Image aspect ratio", slider: BaseFile.View.Layout.imageAspectRatioSlider,
            value: layout.coverAspectRatio(forType: type), format: { String(format: "%.2f", $0) }
        ) {
            .imageAspectRatio($0)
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
                // A new field for each view, so what was typed for one never shows over another, as after Delete View.
                .id(ShownView(index: document.viewIndex, name: document.shownViewName))
        }
    }
}

/// A slider that saves when it's let go, so one drag is one change to the file and one step for Undo. While it moves,
/// the layout already draws with its value, as Obsidian's does. A change made without a drag, from the keyboard or
/// VoiceOver, saves at once.
private struct SettingSlider: View {
    let document: BaseDocument
    let title: String
    let slider: BaseFile.View.Layout.Slider
    /// The value the file gives, which can lie outside the slider's range. Only a move of the slider writes.
    let value: Double
    var format: (Double) -> String = { String(Int($0)) }
    let setting: (Double) -> BaseFile.View.Layout.Setting
    @State private var draft: Double?
    @State private var isDragging = false

    var body: some View {
        let shown = draft ?? value
        LabeledContent(title) {
            HStack(spacing: 6) {
                Slider(value: Binding(get: { shown }, set: { set($0) }), in: slider.range) { editing in
                    isDragging = editing
                    if !editing { endDrag() }
                }
                .labelsHidden()
                .frame(minWidth: 110)
                .accessibilityLabel(title)
                .accessibilityValue(format(shown))
                Text(format(shown))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(width: 34, alignment: .trailing)
                    .accessibilityHidden(true)
            }
        }
        .onDisappear { document.layoutPreview = nil }
    }

    private func set(_ new: Double) {
        let snapped = slider.snapped(new)
        if isDragging {
            draft = snapped
            document.layoutPreview = setting(snapped)
        } else if snapped != value {
            document.setLayout(setting(snapped))
        }
    }

    /// Saves before the preview goes, so the layout doesn't jump back to the old value for a moment.
    private func endDrag() {
        if let draft, draft != value { document.setLayout(setting(draft)) }
        document.layoutPreview = nil
        draft = nil
    }
}

/// The text between a list line's values. What's typed waits in `BaseDocument.separatorDraft` until it's saved.
private struct SeparatorField: View {
    let document: BaseDocument
    /// The view it shows the separator of.
    let view: Int
    /// What the list uses now: the view's separator, or the comma.
    let separator: String
    @State private var text = ""
    @FocusState private var isEditing: Bool

    var body: some View {
        TextField("Property separator", text: Binding(get: { text }, set: { typed in
            text = typed
            document.separatorDraft = (view, typed)
        }))
        .focused($isEditing)
        .onSubmit(document.saveSeparatorDraft)
        .onChange(of: isEditing) { _, editing in if !editing { document.saveSeparatorDraft() } }
        .onAppear { text = separator }
        .onChange(of: separator) { _, separator in if !isEditing { text = separator } }
        .onDisappear(perform: document.saveSeparatorDraft)
    }
}

private struct ShownView: Hashable {
    let index: Int
    let name: String?
}
