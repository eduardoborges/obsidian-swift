import AppKit
import CoreImage
import PDFKit
import VaultKit

/// How a PDF lays out its pages: one under the other, or two side by side with odd pages on the left (1 and 2,
/// then 3 and 4) or even pages on the left (1 alone in the middle of its row, as Obsidian shows it, then 2 and 3).
enum PDFPageLayout: String, CaseIterable, Identifiable {
    case single, oddPagesLeft, evenPagesLeft

    var id: Self { self }

    var title: String {
        switch self {
        case .single: "Single Page"
        case .oddPagesLeft: "Two Pages, Odd Pages Left"
        case .evenPagesLeft: "Two Pages, Even Pages Left"
        }
    }

    var symbol: String {
        switch self {
        case .single: "rectangle.portrait"
        case .oddPagesLeft, .evenPagesLeft: "book.pages"
        }
    }
}

/// What the PDF's sidebar lists.
enum PDFSidebarContent: Hashable {
    case thumbnails, outline
}

/// An entry of the PDF's outline, its table of contents.
struct PDFOutlineEntry: Identifiable {
    /// The entry's place in the outline, as `2.1`, so it stays the same when the document loads again.
    let id: String
    let title: String
    let destination: PDFDestination?
    let children: [PDFOutlineEntry]?

    static func entries(of outline: PDFOutline?, path: String = "") -> [PDFOutlineEntry]? {
        guard let outline, outline.numberOfChildren > 0 else { return nil }
        return (0..<outline.numberOfChildren).compactMap { index in
            guard let child = outline.child(at: index) else { return nil }
            let id = path.isEmpty ? "\(index + 1)" : "\(path).\(index + 1)"
            return PDFOutlineEntry(
                id: id,
                title: child.label?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
                destination: child.destination,
                children: entries(of: child, path: id)
            )
        }
    }
}

/// One PDF on screen, in its own pane or embedded in a note, and what its toolbar and the PDF menu do to it.
@Observable
final class PDFViewerModel {
    enum LoadState: Equatable {
        case loading, loaded, locked, failed
    }

    let file: VaultItem
    /// Opens files and copies links. `nil` in a view with no vault around it.
    @ObservationIgnored weak var vault: VaultModel?
    /// The note a copied link is written from, or the vault folder for the PDF's own pane.
    let linkSource: String

    private(set) var state = LoadState.loading
    private(set) var document: PDFDocument?
    private(set) var outline: [PDFOutlineEntry] = []
    /// Zero-based, as PDFKit counts.
    private(set) var pageIndex = 0
    private(set) var canZoomIn = true
    private(set) var canZoomOut = true
    /// Goes up each time a new view shows the document, so the sidebar's thumbnails follow it.
    private(set) var viewGeneration = 0
    /// Goes up when Go to Page asks the page field for the keyboard.
    private(set) var pageFieldRequests = 0

    var layout = PDFPageLayout.single {
        didSet { if layout != oldValue { applyLayout() } }
    }
    var showsSidebar = false
    var sidebarContent = PDFSidebarContent.thumbnails
    /// Inverts the pages in dark mode, as Obsidian's Adapt to Theme does. One setting for every PDF.
    var adaptsToTheme = UserDefaults.standard.bool(forKey: "pdfAdaptsToTheme") {
        didSet { UserDefaults.standard.set(adaptsToTheme, forKey: "pdfAdaptsToTheme") }
    }

    /// The find bar under the toolbar.
    var isFinding = false
    var findText = "" {
        didSet { if findText != oldValue { find(after: .milliseconds(200)) } }
    }
    var findOptions = PDFFindOptions() {
        didSet { if findOptions != oldValue { find() } }
    }
    /// Every match, in page order, highlighted on the pages.
    private(set) var matches: [PDFSelection] = []
    /// The match selected and scrolled to.
    private(set) var currentMatch: Int?
    private(set) var isSearching = false
    /// Goes up when ⌘F asks the find field for the keyboard.
    private(set) var findFieldRequests = 0

    @ObservationIgnored private(set) weak var view: VaultPDFView?
    @ObservationIgnored private var finding: Task<Void, Never>?
    @ObservationIgnored private var modified: Date?
    /// A page asked for before the view could show it, one-based.
    @ObservationIgnored private var pendingPage: Int?
    /// The page an embed opens at, one-based, whose size sets the embed's height.
    private let openingPage: Int
    @ObservationIgnored private var fitsHeight = false
    @ObservationIgnored nonisolated(unsafe) private var observers: [NSObjectProtocol] = []

    init(file: VaultItem, vault: VaultModel?, linkSource: String = "", page: Int? = nil) {
        self.file = file
        self.vault = vault
        self.linkSource = linkSource
        openingPage = page ?? 1
        // Without #page it still goes to page 1: when autoScales rescales on the first layout, PDFKit keeps the
        // scroll offset and page 1 ends up partway down.
        pendingPage = openingPage
        #if DEBUG
        EditorDriver.pdfViewers.add(self)
        #endif
    }

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    var pageCount: Int { document?.pageCount ?? 0 }

    /// One-based, for the page field and links.
    var pageNumber: Int { pageIndex + 1 }

    /// PDFView's default margins around each page, for before the view exists.
    private static let pageBreakMargins = NSEdgeInsets(top: 4.75, left: 4, bottom: 4.75, right: 4)

    /// The page an embed opens at, as PDFKit fits it to the width, for the embed's height. It's that page and not
    /// the one on screen, so scrolling through pages of other sizes doesn't move the note around the embed.
    var pageFit: PDFPageFit {
        guard let document, document.pageCount > 0,
              let page = document.page(at: min(max(openingPage, 1), document.pageCount) - 1) else { return .a4 }
        let box = page.bounds(for: .cropBox).size
        let size = page.rotation % 180 == 0 ? box : CGSize(width: box.height, height: box.width)
        let margins = view?.pageBreakMargins ?? Self.pageBreakMargins
        return PDFPageFit(
            pageSize: size,
            horizontalMargins: margins.left + margins.right,
            verticalMargins: margins.top + margins.bottom,
            pagesAcross: layout == .single ? 1 : 2
        )
    }

    // MARK: Loading

    /// Reads the file, or reads it again when its modification date changed, staying on the same page. The
    /// vault's index changes with every save of a note, so most calls find the same date and do nothing.
    func load() {
        let modified = (try? FileManager.default.attributesOfItem(atPath: file.url.path(percentEncoded: false)))?[.modificationDate] as? Date
        if state != .loading, modified == self.modified { return }
        let isReload = document != nil
        self.modified = modified
        guard let document = PDFDocument(url: file.url) else {
            self.document = nil
            state = .failed
            return
        }
        if isReload {
            pendingPage = pageNumber
        }
        self.document = document
        outline = PDFOutlineEntry.entries(of: document.outlineRoot) ?? []
        state = document.isLocked ? .locked : .loaded
        if state == .loaded {
            show(document)
        }
        // The old matches point into the pages that were replaced.
        if isFinding {
            find()
        }
    }

    /// Unlocks a PDF that needs a password to open. Returns whether the password worked.
    func unlock(with password: String) -> Bool {
        guard let document, document.unlock(withPassword: password) else { return false }
        outline = PDFOutlineEntry.entries(of: document.outlineRoot) ?? []
        state = .loaded
        show(document)
        return true
    }

    // MARK: The view

    /// Called by the view that shows the document as it's made. SwiftUI is in the middle of an update then, so
    /// the model's own state changes wait a turn.
    func attach(_ view: VaultPDFView) {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        self.view = view
        view.onLayout = { [weak self] in self?.viewDidLayout() }
        view.onCopyLinkToPage = { [weak self] in self?.copyLinkToPage() }

        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: .PDFViewPageChanged, object: view, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.pageDidChange() }
        })
        observers.append(center.addObserver(forName: .PDFViewScaleChanged, object: view, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.scaleDidChange() }
        })
        DispatchQueue.main.async { [weak self] in
            guard let self, self.view === view else { return }
            viewGeneration += 1
            if state == .loaded, let document {
                show(document)
            }
        }
    }

    private func show(_ document: PDFDocument) {
        guard let view else { return }
        if view.document !== document {
            view.document = document
        }
        applyLayout()
        goToPendingPage()
        scaleDidChange()
    }

    private func viewDidLayout() {
        if fitsHeight {
            fitHeight()
        }
        goToPendingPage()
    }

    /// A view without a size yet can't scroll to a page, so the page waits for its first layout.
    private func goToPendingPage() {
        guard let page = pendingPage, let view, let document, view.document === document,
              view.bounds.width > 0, view.bounds.height > 0 else { return }
        pendingPage = nil
        goToPage(page)
    }

    private func pageDidChange() {
        guard let document, let page = view?.currentPage else { return }
        let index = document.index(for: page)
        if index != NSNotFound, index != pageIndex {
            pageIndex = index
        }
    }

    private func scaleDidChange() {
        guard let view else { return }
        canZoomIn = view.canZoomIn
        canZoomOut = view.canZoomOut
    }

    // MARK: Pages

    /// Goes to a page, counted from one. A number past the end goes to the last page.
    func goToPage(_ number: Int) {
        guard let document, document.pageCount > 0 else {
            pendingPage = number
            return
        }
        let index = min(max(number, 1), document.pageCount) - 1
        guard let view, view.document === document, view.bounds.height > 0, let page = document.page(at: index) else {
            pendingPage = number
            return
        }
        // A document set a moment ago isn't laid out for the view's size yet.
        view.layoutDocumentView()
        view.go(to: page)
        pageIndex = index
        pendingPage = nil
    }

    var canGoToPreviousPage: Bool { state == .loaded && pageIndex > 0 }
    var canGoToNextPage: Bool { state == .loaded && pageIndex < pageCount - 1 }

    func goToPreviousPage() {
        view?.goToPreviousPage(nil)
    }

    func goToNextPage() {
        view?.goToNextPage(nil)
    }

    /// Puts the caret in the page field, for PDF › Go to Page.
    func focusPageField() {
        pageFieldRequests += 1
    }

    func go(to entry: PDFOutlineEntry) {
        guard let destination = entry.destination else { return }
        view?.go(to: destination)
    }

    // MARK: Zoom and layout

    func zoomIn() {
        fitsHeight = false
        view?.zoomIn(nil)
    }

    func zoomOut() {
        fitsHeight = false
        view?.zoomOut(nil)
    }

    /// PDFKit's own fit, which follows the view's width as it changes.
    func fitWidth() {
        fitsHeight = false
        view?.autoScales = true
    }

    /// The whole current page in sight, kept as the view's height changes.
    func fitHeight() {
        guard let view, let page = view.currentPage else { return }
        fitsHeight = true
        let box = page.bounds(for: view.displayBox)
        let pageHeight = page.rotation % 180 == 0 ? box.height : box.width
        let margins = view.displaysPageBreaks ? view.pageBreakMargins.top + view.pageBreakMargins.bottom : 0
        guard pageHeight > 0, view.bounds.height > margins else { return }
        let scale = (view.bounds.height - margins) / pageHeight
        view.autoScales = false
        view.scaleFactor = min(max(scale, view.minScaleFactor), view.maxScaleFactor)
        view.go(to: page)
    }

    private func applyLayout() {
        guard let view else { return }
        let page = view.currentPage
        let mode: PDFDisplayMode = layout == .single ? .singlePageContinuous : .twoUpContinuous
        let asBook = layout == .evenPagesLeft
        guard view.displayMode != mode || view.displaysAsBook != asBook else { return }
        view.displayMode = mode
        view.displaysAsBook = asBook
        if let page {
            view.go(to: page)
        }
    }

    /// Inverted colors with the hues turned back, so a red stays red in dark mode.
    static func themeFilters(isDark: Bool, adaptsToTheme: Bool) -> [CIFilter] {
        guard isDark, adaptsToTheme,
              let invert = CIFilter(name: "CIColorInvert"),
              let hue = CIFilter(name: "CIHueAdjust", parameters: [kCIInputAngleKey: Double.pi]) else { return [] }
        return [invert, hue]
    }

    // MARK: Find

    /// Shows the find bar with the caret in its field. Done keeps the text but drops the matches, so this
    /// searches for the text again.
    func showFind() {
        isFinding = true
        findFieldRequests += 1
        if !findText.isEmpty, matches.isEmpty, !isSearching {
            find()
        }
    }

    func closeFind() {
        finding?.cancel()
        isFinding = false
        isSearching = false
        matches = []
        currentMatch = nil
        view?.highlightedSelections = nil
        view?.clearSelection()
        if let view {
            view.window?.makeFirstResponder(view)
        }
    }

    /// Find Next and Find Previous, which wrap around at either end.
    func showMatch(forward: Bool) {
        guard !matches.isEmpty else {
            NSSound.beep()
            return
        }
        let count = matches.count
        let next = currentMatch.map { ($0 + (forward ? 1 : count - 1)) % count } ?? (forward ? 0 : count - 1)
        selectMatch(next)
    }

    /// `3 of 12`, or why there's nothing to step through.
    var findStatus: String {
        if findText.isEmpty { return "" }
        if matches.isEmpty { return isSearching ? "Searching…" : "No matches" }
        let position = currentMatch.map { "\($0 + 1) of " } ?? ""
        return position + (matches.count == 1 ? "1 match" : "\(matches.count) matches")
    }

    /// Starts over after a pause, so typing a word doesn't search for each letter of it.
    private func find(after delay: Duration = .zero) {
        finding?.cancel()
        finding = Task { [weak self] in
            if delay > .zero {
                try? await Task.sleep(for: delay)
            }
            guard !Task.isCancelled else { return }
            await self?.findMatches()
        }
    }

    /// Looks through one page at a time and yields between pages, so a long PDF doesn't hold up typing. The
    /// first match on or after the page on screen is selected as soon as it's found.
    private func findMatches() async {
        matches = []
        currentMatch = nil
        view?.highlightedSelections = nil
        guard let document, state == .loaded, !findText.isEmpty else {
            isSearching = false
            return
        }
        isSearching = true
        let query = findText
        let options = findOptions
        let startPage = pageIndex
        for index in 0..<document.pageCount {
            guard !Task.isCancelled else { return }
            if let page = document.page(at: index), let text = page.string {
                let found = options.ranges(of: query, in: text as NSString).compactMap { page.selection(for: $0) }
                if !found.isEmpty {
                    found.forEach { $0.color = .findHighlightColor }
                    matches += found
                    view?.highlightedSelections = matches
                    if currentMatch == nil, index >= startPage {
                        selectMatch(matches.count - found.count)
                    }
                }
            }
            await Task.yield()
        }
        guard !Task.isCancelled else { return }
        isSearching = false
        if currentMatch == nil, !matches.isEmpty {
            selectMatch(0)
        }
    }

    private func selectMatch(_ index: Int) {
        guard matches.indices.contains(index), let view else { return }
        currentMatch = index
        view.setCurrentSelection(matches[index], animate: false)
        view.go(to: matches[index])
    }

    // MARK: Links and files

    /// `[[Manual.pdf#page=3|Manual, page 3]]`, written the way the vault's Files and links settings ask.
    func linkToPage() -> String? {
        guard let vault, let root = vault.root else { return nil }
        let settings = VaultConfig(vault: root).app
        let formatter = LinkFormatter(resolver: vault.resolver, settings: settings)
        return formatter.link(toPage: pageNumber, of: file, from: linkSource)
    }

    func copyLinkToPage() {
        guard let link = linkToPage() else {
            NSSound.beep()
            return
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(link, forType: .string)
    }

    /// Opens the PDF in its own pane at the page on screen.
    func openInPane() {
        vault?.open(file, at: LinkSubpath(PDFSubpath(page: pageNumber).text))
    }

    func openInDefaultApp() {
        NSWorkspace.shared.open(file.url)
    }

    func showInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting([file.url])
    }
}

/// The PDFKit view a `PDFViewerModel` drives. It tells the model when its size changes, and adds Copy Link to
/// Page to the menu PDFKit gives it.
final class VaultPDFView: PDFView {
    var onLayout: (() -> Void)?
    var onCopyLinkToPage: (() -> Void)?
    private var laidOutSize = CGSize.zero

    /// Adapt to Theme's filters. They go on the document view, which holds only the pages, so the gray around
    /// the pages and the scrollers keep the window's colors, as Obsidian inverts only the pages.
    var pageFilters: [CIFilter] = [] {
        didSet { applyPageFilters() }
    }

    // A new document gets a new document view.
    override var document: PDFDocument? {
        didSet { applyPageFilters() }
    }

    private func applyPageFilters() {
        guard let pages = documentView else { return }
        pages.wantsLayer = true
        pages.layerUsesCoreImageFilters = true
        if pages.contentFilters.count != pageFilters.count {
            pages.contentFilters = pageFilters
        }
        // An inverted shadow would glow around the pages.
        if pageShadowsEnabled != pageFilters.isEmpty {
            pageShadowsEnabled = pageFilters.isEmpty
        }
    }

    /// PDFKit registers the view for dragged files even though it refuses them, and the drag stops there. Without
    /// the registration, a file dragged over a PDF embedded in a note reaches the note's editor, which adds it.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        unregisterDraggedTypes()
    }

    /// PDFKit lays its pages out for the new size first, so the model's fit and page wait a turn.
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        guard newSize != laidOutSize else { return }
        laidOutSize = newSize
        DispatchQueue.main.async { [weak self] in self?.onLayout?() }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = super.menu(for: event) ?? NSMenu()
        if onCopyLinkToPage != nil {
            menu.addItem(.separator())
            let item = NSMenuItem(title: "Copy Link to Page", action: #selector(copyLinkToPage(_:)), keyEquivalent: "")
            item.target = self
            menu.addItem(item)
        }
        return menu
    }

    @objc private func copyLinkToPage(_ sender: Any?) {
        onCopyLinkToPage?()
    }
}
