import SwiftUI
import VaultKit

/// The bar over a base's table, as in Obsidian: the view menu on the left, then the result count, Sort, Group,
/// Filter, Properties, a search field and New. Each button opens a popover that changes the view, and every
/// change goes into the base's YAML.
struct BaseToolbar<Accessory: View>: View {
    let document: BaseDocument
    let vault: VaultModel
    /// What follows New, like an embed's Open button. It stays enabled while the base can't change.
    @ViewBuilder let accessory: Accessory
    @FocusState private var isSearchFocused: Bool
    /// The name typed in the Rename View alert.
    @State private var viewName = ""
    /// The width of the base's column, which the bar has to fit in.
    @State private var width: CGFloat = 0

    /// The full bar needs about 575 pt with a short view name. Below this width the buttons show only their icons.
    private static var compactWidth: CGFloat { 600 }
    /// What the bar needs with icons only, which the base's column keeps as its minimum.
    private static var minimumWidth: CGFloat { 400 }

    private var isCompact: Bool { width < Self.compactWidth }

    var body: some View {
        @Bindable var document = document
        Group {
            if document.isEmbedded, width < Self.minimumWidth {
                // An embed in a narrow place, like a canvas card, scrolls its bar sideways instead of cutting it off.
                ScrollView(.horizontal, showsIndicators: false) { bar }
            } else {
                bar
            }
        }
        // Takes the column's width, at least what the icon-only bar needs. With the full bar's own minimum, the
        // window couldn't shrink far enough for the bar to turn compact. An embed takes the note's width, whatever it is.
        .frame(minWidth: document.isEmbedded ? nil : Self.minimumWidth, maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
        .alert("Rename View", isPresented: $document.isRenamingView) {
            TextField("Name", text: $viewName)
            Button("Rename") { document.renameView(to: viewName) }
            Button("Cancel", role: .cancel) {}
        }
        .onChange(of: document.isRenamingView) { _, isRenaming in
            if isRenaming { viewName = document.shownViewName ?? "" }
        }
        .onChange(of: document.searchFocusRequest) { isSearchFocused = true }
    }

    private var bar: some View {
        HStack(spacing: 6) {
            Group { controls }
                .disabled(!document.canChangeBase || document.table == nil)
            accessory
        }
        .labelStyle(ToolbarLabelStyle(showsTitle: !isCompact))
        .buttonStyle(.borderless)
        .controlSize(.small)
        .padding(.horizontal, document.isEmbedded ? 12 : 20)
        .padding(.vertical, 8)
    }

    @ViewBuilder private var controls: some View {
        panelButton(.views) {
            Label(document.shownViewName ?? "View", systemImage: BaseViewKind.symbol(for: document.currentView?.type ?? "table"))
                .labelStyle(.titleAndIcon)
                .fontWeight(.semibold)
                .lineLimit(1)
            Image(systemName: "chevron.down")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
        .help("Views")
        .accessibilityLabel("View: \(document.shownViewName ?? "none")")
        .contextMenu { ViewActions(document: document) }
        .popover(isPresented: isOpen(.views), arrowEdge: .bottom) { BaseViewsPanel(document: document) }

        Spacer(minLength: 8)

        panelButton(.results) {
            Text(resultCount).monospacedDigit()
        }
        // Titles keep their width, so none wraps mid-word.
        .fixedSize(horizontal: true, vertical: false)
        .help("Results: limit, copy and export")
        .popover(isPresented: isOpen(.results), arrowEdge: .bottom) { BaseResultsPanel(document: document) }

        // An active setting shows in the symbol's shape as well as its color.
        let sortCount = document.currentView?.sort.count ?? 0
        panelButton(.sort) { Label("Sort", systemImage: sortCount > 0 ? "arrow.up.arrow.down.circle.fill" : "arrow.up.arrow.down") }
            .fixedSize(horizontal: true, vertical: false)
            .help(sortCount > 0 ? "Sort rows (sorted by \(count(sortCount, "property", "properties")))" : "Sort rows")
            .tint(sortCount > 0 ? .accentColor : nil)
            .accessibilityValue(sortCount > 0 ? count(sortCount, "property", "properties") : "None")
            .popover(isPresented: isOpen(.sort), arrowEdge: .bottom) { BaseSortPanel(document: document) }

        let groupBy = document.currentView?.groupBy.map { document.base?.title(for: $0.property) ?? $0.property }
        panelButton(.group) { Label("Group", systemImage: groupBy != nil ? "square.stack.3d.up.fill" : "square.stack.3d.up") }
            .fixedSize(horizontal: true, vertical: false)
            .help(groupBy.map { "Group rows (grouped by \($0))" } ?? "Group rows")
            .tint(groupBy != nil ? .accentColor : nil)
            .accessibilityValue(groupBy.map { "By \($0)" } ?? "None")
            .popover(isPresented: isOpen(.group), arrowEdge: .bottom) { BaseGroupPanel(document: document) }

        let filterCount = [document.base?.filters, document.currentView?.filters].compactMap(\.self).map(\.conditionCount).reduce(0, +)
        panelButton(.filter) {
            Label("Filter", systemImage: filterCount > 0 ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease")
        }
        .fixedSize(horizontal: true, vertical: false)
        .help(filterCount > 0 ? "Filter rows (\(count(filterCount, "filter", "filters")) in use)" : "Filter rows")
        .tint(filterCount > 0 ? .accentColor : nil)
        .accessibilityValue(filterCount > 0 ? count(filterCount, "filter", "filters") : "None")
        .popover(isPresented: isOpen(.filter), arrowEdge: .bottom) { BaseFilterPanel(document: document) }

        panelButton(.properties) { Label("Properties", systemImage: "list.bullet.rectangle") }
            .fixedSize(horizontal: true, vertical: false)
            .help("Choose the columns and add formulas")
            .popover(isPresented: isOpen(.properties), arrowEdge: .bottom) { BasePropertiesPanel(document: document) }

        searchField
            .frame(minWidth: 90, maxWidth: 180)

        Button("New", systemImage: "plus") { vault.createNote(inViewOf: document) }
            .fixedSize(horizontal: true, vertical: false)
            .help("New note in this view")
    }

    private func count(_ number: Int, _ singular: String, _ plural: String) -> String {
        "\(number) \(number == 1 ? singular : plural)"
    }

    private var resultCount: String {
        let count = document.table?.rows.count ?? 0
        return count == 1 ? "1 result" : "\(count) results"
    }

    private var searchField: some View {
        @Bindable var document = document
        return HStack(spacing: 4) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField("Search", text: $document.searchText, prompt: Text("Search"))
                .textFieldStyle(.plain)
                .focused($isSearchFocused)
                .onExitCommand { document.searchText = "" }
                .help("Show the rows whose shown values contain the words typed. Not saved.")
            if !document.searchText.isEmpty {
                Button("Clear Search", systemImage: "xmark.circle.fill") { document.searchText = "" }
                    .labelStyle(.iconOnly)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 6))
    }

    private func panelButton<Content: View>(_ panel: BasePanel, @ViewBuilder label: () -> Content) -> some View {
        Button {
            document.openPanel = document.openPanel == panel ? nil : panel
        } label: {
            HStack(spacing: 4) { label() }
        }
    }

    private func isOpen(_ panel: BasePanel) -> Binding<Bool> {
        Binding(
            get: { document.openPanel == panel },
            set: { isOpen in
                if !isOpen, document.openPanel == panel { document.openPanel = nil }
            }
        )
    }
}

extension BaseToolbar where Accessory == EmptyView {
    init(document: BaseDocument, vault: VaultModel) {
        self.init(document: document, vault: vault) { EmptyView() }
    }
}

/// Icon and title, or only the icon when the bar is short of room. VoiceOver reads the title either way.
private struct ToolbarLabelStyle: LabelStyle {
    let showsTitle: Bool

    @ViewBuilder
    func makeBody(configuration: Configuration) -> some View {
        if showsTitle {
            Label(configuration).labelStyle(.titleAndIcon)
        } else {
            Label(configuration).labelStyle(.iconOnly)
        }
    }
}

/// The actions on the view on screen, in the view menu's context menu, the Views popover and the Base menu.
struct ViewActions: View {
    let document: BaseDocument

    var body: some View {
        Menu("Add View") {
            ForEach(BaseViewKind.allCases) { kind in
                Button(kind.title, systemImage: kind.symbol) { document.addView(kind) }
            }
        }
        Button("Duplicate View") { document.duplicateView() }
        Button("Rename View…") { document.isRenamingView = true }
        Picker("View Type", selection: Binding(
            get: { BaseViewKind(rawValue: document.currentView?.type ?? "") },
            set: { if let kind = $0 { document.setViewType(kind) } }
        )) {
            ForEach(BaseViewKind.allCases) { kind in
                Label(kind.title, systemImage: kind.symbol).tag(Optional(kind))
            }
        }
        Divider()
        Button("Move View Up") { document.moveView(from: document.viewIndex, to: document.viewIndex - 1) }
            .disabled(document.viewIndex == 0)
        Button("Move View Down") { document.moveView(from: document.viewIndex, to: document.viewIndex + 1) }
            .disabled(document.viewIndex >= (document.base?.views.count ?? 0) - 1)
        Divider()
        Button("Delete View", role: .destructive) { document.deleteView() }
            .disabled(!document.canDeleteView)
    }
}

/// The base's views. A click shows one, dragging reorders them, and the first one is where the base opens. Under
/// them are the settings of the view on screen, for a cards, list or kanban view.
private struct BaseViewsPanel: View {
    let document: BaseDocument

    var body: some View {
        let views = document.base?.views ?? []
        VStack(alignment: .leading, spacing: 8) {
            Text("Views").font(.headline)
            List {
                ForEach(Array(views.enumerated()), id: \.offset) { index, view in
                    Button {
                        document.viewIndex = index
                        document.openPanel = nil
                    } label: {
                        HStack {
                            Label(view.name, systemImage: BaseViewKind.symbol(for: view.type))
                            Spacer()
                            if index == document.viewIndex {
                                Image(systemName: "checkmark").foregroundStyle(.tint)
                                    .accessibilityLabel("Shown")
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button("Move Up") { document.moveView(from: index, to: index - 1) }.disabled(index == 0)
                        Button("Move Down") { document.moveView(from: index, to: index + 1) }.disabled(index == views.count - 1)
                    }
                }
                .onMove { source, destination in
                    guard let from = source.first else { return }
                    document.moveView(from: from, to: destination > from ? destination - 1 : destination)
                }
            }
            .listStyle(.plain)
            .frame(height: min(CGFloat(views.count) * 28 + 8, 280))
            if document.layoutKind != .table {
                Divider()
                BaseLayoutSettings(document: document)
            }
            Divider()
            ViewActions(document: document)
                .buttonStyle(.borderless)
        }
        .padding(14)
        .frame(width: 320)
    }
}

/// The result count, the row limit, and copying or exporting the rows.
private struct BaseResultsPanel: View {
    let document: BaseDocument
    @State private var limit = "10"
    /// The limit as last loaded or saved. Leaving the field saves only a change from it, so a field left alone
    /// doesn't put back a limit that Undo took away while the popover was open.
    @State private var savedLimit = "10"
    @State private var isLimited = false
    @FocusState private var isEditingLimit: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(document.table.map { $0.rows.count == 1 ? "1 result" : "\($0.rows.count) results" } ?? "")
                .font(.headline)
                .monospacedDigit()
            HStack {
                Toggle("Limit to", isOn: $isLimited)
                    .onChange(of: isLimited) { _, isOn in document.setLimit(isOn ? typedLimit ?? 10 : nil) }
                TextField("Limit", text: $limit)
                    .labelsHidden()
                    .frame(width: 60)
                    .focused($isEditingLimit)
                    .onSubmit(saveLimit)
                    // A number typed and left, by a click elsewhere or by closing the popover, is kept too.
                    .onChange(of: isEditingLimit) { _, isEditing in if !isEditing, limit != savedLimit { saveLimit() } }
                    .disabled(!isLimited)
                Stepper("Limit", value: Binding(get: { typedLimit ?? 10 }, set: { limit = String($0); saveLimit() }), in: 1...100_000)
                    .labelsHidden()
                    .disabled(!isLimited)
                Text("results")
            }
            Divider()
            Button("Copy to Clipboard", systemImage: "doc.on.doc") {
                document.copyResults()
                document.openPanel = nil
            }
            .help("Copy the rows as a table, for a note or a spreadsheet")
            Button("Export CSV…", systemImage: "square.and.arrow.up") {
                document.openPanel = nil
                document.exportCSV()
            }
        }
        .buttonStyle(.borderless)
        .padding(14)
        .frame(width: 280, alignment: .leading)
        .onAppear {
            limit = String(document.currentView?.limit ?? 10)
            savedLimit = limit
            isLimited = document.currentView?.limit != nil
        }
        .onDisappear { if limit != savedLimit { saveLimit() } }
    }

    /// The limit typed, when it's a whole number above 0.
    private var typedLimit: Int? {
        Int(limit.trimmingCharacters(in: .whitespaces)).flatMap { $0 > 0 ? $0 : nil }
    }

    private func saveLimit() {
        guard isLimited, let typedLimit else { return }
        document.setLimit(typedLimit)
        savedLimit = limit
    }
}

private extension BaseFile.Filter {
    /// The conditions in the filter, all the way down.
    var conditionCount: Int {
        switch self {
        case .expression: 1
        case .and(let filters), .or(let filters), .not(let filters): filters.map(\.conditionCount).reduce(0, +)
        }
    }
}
