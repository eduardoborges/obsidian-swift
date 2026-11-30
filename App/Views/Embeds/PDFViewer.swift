import PDFKit
import SwiftUI
import VaultKit

/// A PDF with its toolbar and sidebar: the whole detail area for a PDF opened on its own, or a box in a note for
/// an embedded one, whose pages are as tall as `embedHeight` says, with the toolbar on top.
struct PDFViewer: View {
    enum Style {
        case pane, embed
    }

    let model: PDFViewerModel
    let style: Style
    /// `nil` for the pane, which fills the window.
    var embedHeight: PDFEmbedHeight? = nil

    /// A locked or broken PDF in a note shows why in a box this tall.
    private static let embeddedProblemHeight: CGFloat = 260

    private var sidebarWidth: CGFloat {
        style == .pane ? 200 : 132
    }

    var body: some View {
        switch model.state {
        case .loading:
            PDFEmbedPagesLayout(height: embedHeight, fit: model.pageFit, sidebarWidth: 0) {
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        case .failed:
            PDFProblemView(model: model, title: "Can't Open This PDF", message: "The file isn't a PDF the app can read.")
                .frame(height: embedHeight == nil ? nil : Self.embeddedProblemHeight)
        case .locked:
            PDFUnlockView(model: model, focusesField: style == .pane)
                .frame(height: embedHeight == nil ? nil : Self.embeddedProblemHeight)
        case .loaded:
            VStack(spacing: 0) {
                PDFToolbar(model: model, style: style)
                if model.isFinding {
                    PDFFindBar(model: model)
                }
                Divider()
                PDFEmbedPagesLayout(height: embedHeight, fit: model.pageFit, sidebarWidth: model.showsSidebar ? sidebarWidth + 1 : 0) {
                    HStack(spacing: 0) {
                        if model.showsSidebar {
                            PDFSidebar(model: model, style: style)
                                .frame(width: sidebarWidth)
                            Divider()
                        }
                        PDFKitView(model: model, adaptsToTheme: model.adaptsToTheme)
                            .accessibilityLabel("Pages of \(model.file.name)")
                    }
                }
            }
        }
    }
}

/// Makes an embed's pages as tall as `height` says for the width they get, which is what's left beside the
/// sidebar. Without a height, as in the pane, it takes whatever room it's offered.
struct PDFEmbedPagesLayout: Layout {
    let height: PDFEmbedHeight?
    let fit: PDFPageFit
    let sidebarWidth: CGFloat

    /// For a proposal without a width, which the note's layouts don't make.
    private static let fallbackWidth: CGFloat = 600

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let height else {
            return subviews.first?.sizeThatFits(proposal) ?? .zero
        }
        let width = proposal.width ?? Self.fallbackWidth
        return CGSize(width: width, height: height.pagesHeight(width: max(width - sidebarWidth, 0), fit: fit))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for subview in subviews {
            subview.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
        }
    }
}

/// PDFKit's view, which the model drives.
struct PDFKitView: NSViewRepresentable {
    let model: PDFViewerModel
    let adaptsToTheme: Bool

    func makeNSView(context: Context) -> VaultPDFView {
        let view = VaultPDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displaysPageBreaks = true
        model.attach(view)
        return view
    }

    func updateNSView(_ view: VaultPDFView, context: Context) {
        let filters = PDFViewerModel.themeFilters(isDark: context.environment.colorScheme == .dark, adaptsToTheme: adaptsToTheme)
        if view.pageFilters.count != filters.count {
            view.pageFilters = filters
        }
    }
}

// MARK: - Toolbar

/// The PDF's controls: sidebar, page, zoom, layout, Adapt to Theme, and for an embed, a button that opens the
/// PDF in its own pane. The PDF menu has the same actions.
struct PDFToolbar: View {
    @Bindable var model: PDFViewerModel
    let style: PDFViewer.Style

    var body: some View {
        HStack(spacing: 8) {
            if style == .embed {
                Label(model.file.name, systemImage: "doc.richtext")
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(.secondary)
                    .help(model.file.path)
                Spacer(minLength: 8)
            }
            GlassEffectContainer {
                HStack(spacing: 2) {
                    Toggle(isOn: $model.showsSidebar) {
                        Label("Sidebar", systemImage: "sidebar.left")
                    }
                    .toggleStyle(.button)
                    .help(model.showsSidebar ? "Hide thumbnails and outline" : "Show thumbnails and outline")
                    Divider().frame(height: 16)
                    PDFPageField(model: model)
                    Divider().frame(height: 16)
                    Button("Zoom Out", systemImage: "minus.magnifyingglass") { model.zoomOut() }
                        .help("Zoom out")
                        .disabled(!model.canZoomOut)
                    Button("Zoom In", systemImage: "plus.magnifyingglass") { model.zoomIn() }
                        .help("Zoom in")
                        .disabled(!model.canZoomIn)
                    Button("Fit Width", systemImage: "arrow.left.and.right") { model.fitWidth() }
                        .help("Fit the page's width")
                    Button("Fit Height", systemImage: "arrow.up.and.down") { model.fitHeight() }
                        .help("Fit the whole page")
                    Divider().frame(height: 16)
                    Menu {
                        Picker("Page Layout", selection: $model.layout) {
                            ForEach(PDFPageLayout.allCases) { layout in
                                Text(layout.title).tag(layout)
                            }
                        }
                        .pickerStyle(.inline)
                    } label: {
                        Label("Page Layout", systemImage: model.layout.symbol)
                    }
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("Show one page or two side by side")
                    Toggle(isOn: $model.adaptsToTheme) {
                        Label("Adapt to Theme", systemImage: "circle.lefthalf.filled")
                    }
                    .toggleStyle(.button)
                    .help(model.adaptsToTheme ? "Show the pages' own colors in dark mode" : "Invert the pages' colors in dark mode")
                    Button("Copy Link to Page", systemImage: "link") { model.copyLinkToPage() }
                        .help("Copy a link to page \(model.pageNumber)")
                    Button("Find", systemImage: "magnifyingglass") { model.showFind() }
                        .help("Find text in the PDF")
                    if style == .embed {
                        Divider().frame(height: 16)
                        Button("Open", systemImage: "arrow.up.forward.square") { model.openInPane() }
                            .help("Open “\(model.file.name)” at this page")
                    }
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .glassEffect(.regular, in: .capsule)
            }
            .fixedSize()
        }
        .padding(.horizontal, style == .embed ? 12 : 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
    }
}

/// Finds text in the PDF and steps through the matches. Return goes to the next one, Shift-Return to the one
/// before, and Esc closes the bar.
struct PDFFindBar: View {
    @Bindable var model: PDFViewerModel
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 8) {
            TextField("Find in PDF", text: $model.findText, prompt: Text("Find in PDF"))
                .textFieldStyle(.roundedBorder)
                .frame(minWidth: 120, maxWidth: 260)
                .focused($isFocused)
                .onSubmit { model.showMatch(forward: true) }
                .onKeyPress(.return, phases: .down) { press in
                    guard press.modifiers.contains(.shift) else { return .ignored }
                    model.showMatch(forward: false)
                    return .handled
                }
                .onExitCommand { model.closeFind() }
                .help("Type to find text in the PDF")
            Text(model.findStatus)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize()
                .accessibilityAddTraits(.updatesFrequently)
            ControlGroup {
                Button("Previous Match", systemImage: "chevron.up") { model.showMatch(forward: false) }
                    .help("Previous match (⇧⌘G)")
                Button("Next Match", systemImage: "chevron.down") { model.showMatch(forward: true) }
                    .help("Next match (⌘G)")
            }
            .labelStyle(.iconOnly)
            .fixedSize()
            .disabled(model.matches.isEmpty)
            Menu {
                Toggle("Match Case", isOn: $model.findOptions.matchesCase)
                Toggle("Whole Words", isOn: $model.findOptions.matchesWholeWords)
                Toggle("Match Diacritics", isOn: $model.findOptions.matchesDiacritics)
            } label: {
                Label("Find Options", systemImage: "line.3.horizontal.decrease.circle")
            }
            .labelStyle(.iconOnly)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Match case, whole words or diacritics")
            Spacer(minLength: 0)
            Button("Done") { model.closeFind() }
                .help("Close the find bar (Esc)")
        }
        .controlSize(.small)
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
        .onAppear { isFocused = true }
        .onChange(of: model.findFieldRequests) { isFocused = true }
    }
}

/// `3 of 12`, where the 3 is a field: typing a number and Return goes to that page.
struct PDFPageField: View {
    let model: PDFViewerModel
    @State private var text = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 4) {
            TextField("Page", text: $text)
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .frame(width: 44)
                .focused($isFocused)
                .onSubmit(goToTypedPage)
                .accessibilityLabel("Page")
                .accessibilityValue("\(model.pageNumber) of \(model.pageCount)")
                .help("Type a page number and press Return to go there")
            Text("of \(model.pageCount)")
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .fixedSize()
                .accessibilityHidden(true)
        }
        .onAppear(perform: showCurrentPage)
        .onChange(of: model.pageNumber) { if !isFocused { showCurrentPage() } }
        .onChange(of: isFocused) { if !isFocused { showCurrentPage() } }
        .onChange(of: model.pageFieldRequests) { isFocused = true }
    }

    private func goToTypedPage() {
        if let number = Int(text.trimmingCharacters(in: .whitespaces)) {
            model.goToPage(number)
        } else {
            NSSound.beep()
        }
        showCurrentPage()
    }

    private func showCurrentPage() {
        text = "\(model.pageNumber)"
    }
}

// MARK: - Sidebar

/// Thumbnails of every page, or the PDF's outline.
struct PDFSidebar: View {
    @Bindable var model: PDFViewerModel
    let style: PDFViewer.Style
    @State private var selectedEntry: String?

    var body: some View {
        VStack(spacing: 0) {
            // Symbols, since "Thumbnails" and "Outline" don't fit side by side in the sidebar. The names match
            // the PDF menu's.
            Picker("Sidebar", selection: $model.sidebarContent) {
                Image(systemName: "rectangle.grid.1x2")
                    .accessibilityLabel("Thumbnails")
                    .tag(PDFSidebarContent.thumbnails)
                Image(systemName: "list.bullet.indent")
                    .accessibilityLabel("Outline")
                    .tag(PDFSidebarContent.outline)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(style == .embed ? .small : .regular)
            .padding(8)
            .help("Show page thumbnails or the PDF's outline")
            Divider()
            switch model.sidebarContent {
            case .thumbnails:
                PDFThumbnails(model: model, viewGeneration: model.viewGeneration, adaptsToTheme: model.adaptsToTheme, style: style)
                    .accessibilityLabel("Page thumbnails")
            case .outline where model.outline.isEmpty:
                ContentUnavailableView("No Outline", systemImage: "list.bullet.indent", description: Text("This PDF has no table of contents."))
                    .controlSize(.small)
            case .outline:
                List(model.outline, children: \.children, selection: $selectedEntry) { entry in
                    Text(entry.title)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(.rect)
                        .help(entry.title)
                        // A click on the selected row doesn't change the selection, and it still has to go
                        // there, as after scrolling away.
                        .simultaneousGesture(TapGesture().onEnded { model.go(to: entry) })
                }
                .listStyle(.sidebar)
                .onChange(of: selectedEntry) { goToSelectedEntry() }
                .onKeyPress(.return) {
                    guard selectedEntry != nil else { return .ignored }
                    goToSelectedEntry()
                    return .handled
                }
            }
        }
    }

    private func goToSelectedEntry() {
        if let entry = find(selectedEntry, in: model.outline) {
            model.go(to: entry)
        }
    }

    private func find(_ id: String?, in entries: [PDFOutlineEntry]) -> PDFOutlineEntry? {
        guard let id else { return nil }
        for entry in entries {
            if entry.id == id { return entry }
            if let found = find(id, in: entry.children ?? []) { return found }
        }
        return nil
    }
}

/// PDFKit's thumbnail strip, which follows the page on screen and goes to the page clicked.
struct PDFThumbnails: NSViewRepresentable {
    let model: PDFViewerModel
    /// Changes when a new view shows the document, which the strip has to follow.
    let viewGeneration: Int
    let adaptsToTheme: Bool
    let style: PDFViewer.Style

    func makeNSView(context: Context) -> PDFThumbnailView {
        let view = PDFThumbnailView()
        view.maximumNumberOfColumns = 1
        view.allowsDragging = false
        view.allowsMultipleSelection = false
        view.backgroundColor = .clear
        view.thumbnailSize = style == .pane ? CGSize(width: 120, height: 160) : CGSize(width: 72, height: 96)
        view.wantsLayer = true
        view.layerUsesCoreImageFilters = true
        return view
    }

    func updateNSView(_ view: PDFThumbnailView, context: Context) {
        if view.pdfView !== model.view {
            view.pdfView = model.view
        }
        let filters = PDFViewerModel.themeFilters(isDark: context.environment.colorScheme == .dark, adaptsToTheme: adaptsToTheme)
        if view.contentFilters.count != filters.count {
            view.contentFilters = filters
        }
    }
}

// MARK: - States

/// Why a PDF can't show, with ways to open it elsewhere.
struct PDFProblemView: View {
    let model: PDFViewerModel
    let title: String
    let message: String

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: "doc.badge.ellipsis")
        } description: {
            Text(message)
        } actions: {
            Button("Open in Default App", action: model.openInDefaultApp)
            Button("Show in Finder", action: model.showInFinder)
        }
    }
}

/// A PDF that needs a password before it shows.
struct PDFUnlockView: View {
    let model: PDFViewerModel
    /// Puts the caret in the password field as the view shows. Only the PDF's own pane does: an embed would
    /// take the keyboard from the note it's in.
    let focusesField: Bool
    @State private var password = ""
    @State private var failed = false
    @FocusState private var isFieldFocused: Bool

    var body: some View {
        ContentUnavailableView {
            Label("This PDF Is Locked", systemImage: "lock.doc")
        } description: {
            Text(failed ? "That password didn't work. Try again." : "Enter its password to read it.")
        } actions: {
            SecureField("Password", text: $password)
                .textFieldStyle(.roundedBorder)
                .frame(width: 200)
                .focused($isFieldFocused)
                .onSubmit(unlock)
            Button("Unlock", action: unlock)
                .buttonStyle(.glassProminent)
                .disabled(password.isEmpty)
        }
        .onAppear {
            if focusesField { isFieldFocused = true }
        }
    }

    private func unlock() {
        failed = !model.unlock(with: password)
        password = ""
        if failed {
            isFieldFocused = true
            AccessibilityNotification.Announcement("That password didn't work").post()
        }
    }
}

// MARK: - Pane and embeds

/// A PDF opened on its own, filling the detail area.
struct PDFPane: View {
    let item: VaultItem
    let vault: VaultModel
    @State private var model: PDFViewerModel

    init(item: VaultItem, vault: VaultModel) {
        self.item = item
        self.vault = vault
        _model = State(initialValue: PDFViewerModel(file: item, vault: vault))
    }

    var body: some View {
        PDFViewer(model: model, style: .pane)
            .focusedSceneValue(\.pdfViewer, model)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .underPageBackgroundColor))
            // The index sees the file change on disk. The model reads it again only when its date changed.
            .task(id: vault.indexGeneration) {
                model.load()
                takePendingAnchor()
                takePendingFocus()
            }
            .onChange(of: vault.pendingAnchor) { takePendingAnchor() }
            .onChange(of: vault.pendingFocus) { takePendingFocus() }
    }

    /// A link to the PDF names its page, as in `[[Manual.pdf#page=3]]`. A link without one, to the PDF already
    /// open, goes back to the first page, as one to an open note scrolls it to the top. A `#selection=` from
    /// Obsidian opens its page only.
    private func takePendingAnchor() {
        guard let anchor = vault.pendingAnchor, anchor.path == item.path, model.state != .loading else { return }
        vault.pendingAnchor = nil
        model.goToPage(PDFSubpath(anchor.subpath).page ?? 1)
    }

    /// The pages take the keyboard after the quick switcher opens the PDF, so the arrow keys scroll them.
    private func takePendingFocus() {
        guard vault.pendingFocus == item.path, model.state != .loading else { return }
        vault.pendingFocus = nil
        Task {
            for _ in 0..<10 {
                if let view = model.view, let window = view.window {
                    window.makeFirstResponder(view)
                    return
                }
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }
}

extension EnvironmentValues {
    /// Set where an embed fills a frame of its own, as on a canvas card, rather than taking the room it wants in
    /// a note.
    @Entry var embedFillsFrame = false
}

/// A PDF embedded in a note, in reading view or the editor: the viewer at the page `#page=` names, one page tall
/// or as tall as `#height=` asks. On a canvas card it's a picture of that page.
struct PDFEmbedView: View {
    let request: EmbedRequest
    @Environment(\.embedFillsFrame) private var fillsFrame

    var body: some View {
        let subpath = PDFSubpath(request.subpath ?? "")
        if fillsFrame {
            PDFPagePreview(file: request.file, page: subpath.page ?? 1, generation: request.context.vault?.indexGeneration ?? 0)
                .id(request.file.url)
        } else {
            PDFEmbedViewer(request: request, page: subpath.page, height: subpath.embedHeight)
                .id(request.file.url)
        }
    }
}

/// The viewer in a note, which keeps its own page, zoom and layout while the note changes around it.
private struct PDFEmbedViewer: View {
    let request: EmbedRequest
    let page: Int?
    let height: PDFEmbedHeight
    @State private var model: PDFViewerModel

    init(request: EmbedRequest, page: Int?, height: PDFEmbedHeight) {
        self.request = request
        self.page = page
        self.height = height
        _model = State(initialValue: PDFViewerModel(
            file: request.file, vault: request.context.vault, linkSource: request.context.notePath, page: page
        ))
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10)
        PDFViewer(model: model, style: .embed, embedHeight: height)
            .focusedValue(\.pdfViewer, model)
            .contextMenu { EmbedFileMenu(request: request) }
            .frame(maxWidth: .infinity)
            .background(Color(nsColor: .underPageBackgroundColor))
            .clipShape(shape)
            .overlay(shape.strokeBorder(.separator))
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Embedded PDF \(request.file.name)")
            .task(id: request.context.vault?.indexGeneration ?? 0) {
                model.load()
            }
            // Editing the link's `#page=` moves the viewer there.
            .onChange(of: page) {
                if let page { model.goToPage(page) }
            }
    }
}

/// A picture of one page, for a canvas card. The canvas scales its cards, which a PDFKit view wouldn't follow.
struct PDFPagePreview: View {
    let file: VaultItem
    let page: Int
    let generation: Int
    @State private var image: NSImage?
    @State private var failed = false
    /// What the picture shows. The vault's index changes with every save of a note, and the page is drawn again
    /// only when it or the file changed.
    @State private var shown: Shown?

    private struct Load: Hashable {
        let page: Int
        let generation: Int
    }

    private struct Shown: Equatable {
        let page: Int
        let modified: Date?
    }

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .shadow(radius: 1)
                    .padding(8)
                    .accessibilityLabel("Page \(page) of \(file.name)")
            } else if failed {
                Label("Can't show this PDF", systemImage: "doc.badge.ellipsis")
                    .foregroundStyle(.secondary)
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .underPageBackgroundColor))
        .task(id: Load(page: page, generation: generation)) {
            let attributes = try? FileManager.default.attributesOfItem(atPath: file.url.path(percentEncoded: false))
            let wanted = Shown(page: page, modified: attributes?[.modificationDate] as? Date)
            guard wanted != shown else { return }
            shown = wanted
            guard let document = PDFDocument(url: file.url), !document.isLocked, document.pageCount > 0,
                  let pdfPage = document.page(at: min(max(page, 1), document.pageCount) - 1) else {
                image = nil
                failed = true
                return
            }
            image = pdfPage.thumbnail(of: CGSize(width: 800, height: 800), for: .cropBox)
            failed = false
        }
    }
}
