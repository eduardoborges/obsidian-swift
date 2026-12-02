import SwiftUI
import VaultKit

struct ContentView: View {
    @Bindable var vault: VaultModel
    @State private var search = ""
    #if DEBUG
    @Environment(\.openSettings) private var openSettings
    #endif
    @State private var columnVisibility = NavigationSplitViewVisibility.automatic
    @FocusState private var isSearchFocused: Bool

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            SidebarView(vault: vault, search: search)
                .searchable(text: $search, placement: .sidebar, prompt: "Search")
                .searchFocused($isSearchFocused)
                .navigationSplitViewColumnWidth(min: 200, ideal: 250, max: 400)
        } detail: {
            DetailView(vault: vault)
        }
        .environment(\.typography, vault.typography)
        // VoiceOver stays in the quick switcher or the command palette while it's open.
        .accessibilityHidden(vault.isShowingQuickOpen || vault.commandPalette != nil)
        .overlay {
            if vault.isShowingQuickOpen {
                QuickOpenPanel(vault: vault)
            } else if let palette = vault.commandPalette {
                CommandPalettePanel(palette: palette)
            }
        }
        // ⌘O still works from the palette's field, and the quick switcher takes its place.
        .onChange(of: vault.isShowingQuickOpen) {
            if vault.isShowingQuickOpen {
                vault.commandPalette?.close()
            }
        }
        .focusedSceneValue(\.searchInVault, vault.root == nil ? nil : SearchInVaultAction(perform: focusSearch))
        .obsidianNavigationKeys(vault)
        .zoomKeys(vault)
        #if DEBUG
        .task {
            // `scripts/snapshot.sh` types a query with OS_SEARCH, once the vault has loaded.
            if let query = ProcessInfo.processInfo.environment["OS_SEARCH"], !query.isEmpty {
                try? await Task.sleep(for: .seconds(1))
                search = query
            }
        }
        .task {
            // And opens the Settings window with OS_SETTINGS, which only a view can do.
            if let tab = ProcessInfo.processInfo.environment["OS_SETTINGS"], !tab.isEmpty {
                let shown: SettingsTab = switch tab {
                case "files": .filesAndLinks
                case "appearance": .appearance
                default: .editor
                }
                UserDefaults.standard.set(shown.rawValue, forKey: "settingsTab")
                openSettings()
            }
        }
        #endif
        .fileImporter(isPresented: $vault.isChoosingVault, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result {
                vault.openVault(at: url)
            }
        }
        .fileDialogs(vault)
        .sheet(isPresented: $vault.isChoosingTemplate) {
            TemplatePicker(vault: vault)
        }
        .onChange(of: vault.searchRequest) {
            // An `obsidian://search` link fills the sidebar's search field.
            guard let query = vault.searchRequest else { return }
            vault.searchRequest = nil
            search = query
            focusSearch()
        }
        .onChange(of: vault.renamingPath) {
            // A row is renamed in place, so the sidebar has to show, with the file tree rather than search results.
            guard let path = vault.renamingPath else { return }
            showFileTree()
            if FileExplorer.filtered(vault.explorerTree, matching: vault.explorerFilter).item(atPath: path) == nil {
                vault.explorerFilter = ""
            }
        }
        .onChange(of: vault.sidebarReveal) {
            if vault.sidebarReveal?.showsSidebar == true {
                showFileTree()
            }
        }
        .onChange(of: vault.isFocusingExplorerFilter) {
            if vault.isFocusingExplorerFilter {
                showFileTree()
            }
        }
        .onChange(of: vault.isRenamingTitle) {
            // A new file's name is set, so typing goes on in the file.
            guard !vault.isRenamingTitle, let path = vault.focusAfterTitleRename else { return }
            vault.focusAfterTitleRename = nil
            vault.pendingFocus = path
        }
        .alert(
            "Something went wrong",
            isPresented: Binding(get: { vault.errorMessage != nil }, set: { if !$0 { vault.errorMessage = nil } }),
            presenting: vault.errorMessage
        ) { _ in
            Button("OK") {}
        } message: { message in
            Text(message)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            vault.refreshFromDisk()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willResignActiveNotification)) { _ in
            vault.openNote?.saveIfNeeded()
            vault.saveBaseSource()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
            vault.closeOpenNote()
            vault.closeBaseSource()
            // As a click outside the popover does: a formula that parses is saved.
            vault.openBase?.closeFormulaEditor()
            // A cell left mid-edit is saved, a picked date included, as switching to another note saves it.
            vault.openBase?.commitEdit()
        }
    }

    /// Shows the sidebar, with the file tree rather than search results.
    private func showFileTree() {
        if columnVisibility == .detailOnly {
            columnVisibility = .all
        }
        search = ""
    }

    private func focusSearch() {
        guard columnVisibility == .detailOnly else {
            isSearchFocused = true
            return
        }
        columnVisibility = .all
        // A hidden sidebar has no search field until it slides back in.
        Task {
            try? await Task.sleep(for: .milliseconds(250))
            isSearchFocused = true
        }
    }
}

private struct DetailView: View {
    @Bindable var vault: VaultModel

    var body: some View {
        content
            .inspector(isPresented: $vault.isShowingBacklinks) {
                SidePanes(vault: vault)
                    .inspectorColumnWidth(min: 240, ideal: 300, max: 440)
            }
            .navigationTitle(title)
            .navigationSubtitle(subtitle)
            .toolbarTitleMenu {
                if let item = vault.selectedItem {
                    Button("Rename…") { vault.isRenamingTitle = true }
                    Button("Move To…") { vault.moveRequest = MoveRequest(items: [item]) }
                        .disabled(!vault.canMove(item))
                    if item.kind != .folder {
                        Button("Copy Obsidian URL") { vault.copyObsidianURL(for: item) }
                    }
                    Divider()
                    Button("Delete", role: .destructive) { vault.requestDelete(item) }
                }
            }
            .titlePopover(isPresented: $vault.isRenamingTitle) {
                if let item = vault.selectedItem {
                    // Another file selected while it's open starts from that file's name.
                    RenamePopover(item: item, vault: vault)
                        .id(item.path)
                }
            }
            .toolbar {
                ToolbarItemGroup(placement: .navigation) {
                    Button("Back", systemImage: "chevron.backward") { vault.goBack() }
                        .help("Go back (⌘[)")
                        .disabled(!vault.canGoBack || vault.isShowingQuickOpen)
                    Button("Forward", systemImage: "chevron.forward") { vault.goForward() }
                        .help("Go forward (⌘])")
                        .disabled(!vault.canGoForward || vault.isShowingQuickOpen)
                }

                ToolbarItem(placement: .primaryAction) {
                    Picker("View", selection: $vault.mode) {
                        Label("Edit", systemImage: "pencil")
                            .accessibilityLabel("Edit")
                            .tag(NoteMode.editing)
                        Label("Read", systemImage: "book")
                            .accessibilityLabel("Read")
                            .tag(NoteMode.reading)
                    }
                    .pickerStyle(.segmented)
                    .help("Switch between editing and reading (⌘E)")
                    .disabled(vault.openNote == nil)
                }

                ToolbarSpacer(.fixed)

                ToolbarItem(placement: .primaryAction) {
                    Button("New Note", systemImage: "square.and.pencil") {
                        vault.createNote()
                    }
                    .help("New note (⌘N)")
                    .disabled(vault.root == nil)
                }

                ToolbarSpacer(.fixed)

                ToolbarItem(placement: .primaryAction) {
                    Toggle(isOn: $vault.isShowingBacklinks) {
                        Label("Inspector", systemImage: "sidebar.trailing")
                    }
                    .help(vault.isShowingBacklinks ? "Hide the inspector (⌥⌘I)" : "Show backlinks, links, the outline, tags and properties (⌥⌘I)")
                    .disabled(vault.root == nil)
                }

                ToolbarItem(placement: .primaryAction) {
                    OpenFileMenu(vault: vault)
                }
            }
    }

    @ViewBuilder
    private var content: some View {
        if vault.root == nil {
            ContentUnavailableView {
                Label("No Vault Open", systemImage: "books.vertical")
            } description: {
                Text("Open a folder of Markdown notes, like an Obsidian vault.")
            } actions: {
                Button("Open Vault…") { vault.isChoosingVault = true }
                    .buttonStyle(.glassProminent)
                    .controlSize(.large)
            }
        } else if let note = vault.openNote {
            NoteView(note: note, vault: vault)
                .environment(\.typography, vault.noteTypography)
                // Each note gets its own properties panel and settings. A rename or move keeps the session, so the
                // editor stays, with its caret, scroll and undo steps.
                .id(ObjectIdentifier(note))
        } else if let base = vault.openBase {
            if vault.showsBaseSource {
                BaseSourceView(document: base, vault: vault)
            } else {
                BaseView(document: base, vault: vault)
            }
        } else if let item = vault.selectedItem, item.kind == .canvas {
            CanvasView(item: item, vault: vault)
                .id(item.path)
        } else if let item = vault.selectedItem, item.kind == .attachment {
            AttachmentView(item: item, vault: vault)
        } else {
            ContentUnavailableView("No Note Selected", systemImage: "doc.text", description: Text("Pick a note in the sidebar."))
        }
    }

    private var title: String {
        vault.selectedItem?.name ?? vault.root?.lastPathComponent ?? "Obsidian Swift"
    }

    private var subtitle: String {
        guard let path = vault.selectedItem?.path else { return "" }
        return path.split(separator: "/").dropLast().joined(separator: " › ")
    }
}
