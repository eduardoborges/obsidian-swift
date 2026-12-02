import SwiftUI
import UniformTypeIdentifiers
import VaultKit

struct NoteView: View {
    @Bindable var note: NoteSession
    let vault: VaultModel
    /// What the editor embeds, for File › Embedded Files.
    @State private var editorEmbeds: [Embed] = []
    /// The embed selected in the editor, for Edit › Edit Embed Link.
    @State private var selectedEmbed: SelectedEmbed?
    @State private var propertySettings: PropertySettings
    /// The properties panel, shared by the editor and reading view so a row being added survives switching.
    @State private var properties: PropertiesPanelModel
    /// What's folded, shared by the editor and reading view.
    @State private var folding: NoteFolding

    init(note: NoteSession, vault: VaultModel) {
        _note = Bindable(note)
        self.vault = vault
        let settings = PropertySettings(root: vault.root)
        _propertySettings = State(initialValue: settings)
        let properties = PropertiesPanelModel(settings: settings, notePath: note.item.path, resolver: vault.resolver)
        properties.suggester = PropertySuggester(vault: vault, notePath: note.item.path)
        properties.suggester?.note = note
        _properties = State(initialValue: properties)
        _folding = State(initialValue: NoteFolding(note: note, vault: vault))
    }

    var body: some View {
        Group {
            switch vault.mode {
            case .editing where vault.showsMarkdownSource:
                MarkdownEditor(
                    text: $note.text, isComposing: $note.isComposing, selection: selection ?? anchorCaret,
                    onSelect: { clearSelection(); clearAnchor() }, takesFocus: takesFocus, onFocus: clearFocus,
                    place: anchor?.place, onPlace: clearAnchor,
                    session: note, readableLineLength: vault.config.readableLineLength, spellcheck: vault.config.spellcheck,
                    pairing: EditingRules.Pairing(vault.config.app), convertsPastedHTML: vault.config.app.autoConvertHtml,
                    vault: vault, notePath: note.item.path, inlineTitle: inlineTitle, folding: folding, foldKinds: vault.foldKinds
                )
                    .ignoresSafeArea(edges: hasBanner ? [] : .top)
                    // Stores the folds' lines, which typing here moved, once rather than on every keystroke.
                    .onDisappear { folding.keep(note.text) }
            case .editing:
                VisualEditor(
                    text: $note.text, isComposing: $note.isComposing, resolver: vault.resolver,
                    notePath: note.item.path, vault: vault, indexGeneration: vault.indexGeneration,
                    onEmbedsChange: { editorEmbeds = $0 }, onEmbedSelection: { selectedEmbed = $0 },
                    selection: selection, onSelect: clearSelection, takesFocus: takesFocus, onFocus: clearFocus,
                    anchor: anchor, onAnchor: clearAnchor, session: note, properties: properties,
                    propertiesDisplay: propertySettings.display, readableLineLength: vault.config.readableLineLength,
                    spellcheck: vault.config.spellcheck, folding: folding, foldKinds: vault.foldKinds,
                    gutter: GutterOptions(showsLineNumbers: vault.config.showLineNumber, showsIndentGuides: vault.config.showIndentGuide),
                    inlineTitle: inlineTitle
                ) { link in
                    vault.follow(link, from: note.item.path)
                }
                .focusedSceneValue(\.embeddedFiles, EmbeddedFiles(
                    embeds: editorEmbeds,
                    context: BlockContext(resolver: vault.resolver, notePath: note.item.path, vault: vault)
                ))
                .focusedSceneValue(\.selectedEmbed, selectedEmbed)
                // Text scrolls under the toolbar, but not under a banner, which would hide the first lines.
                .ignoresSafeArea(edges: hasBanner ? [] : .top)
            case .reading:
                ReadingView(note: note, vault: vault, properties: properties, folding: folding, inlineTitle: inlineTitle)
            }
        }
        .focusedSceneValue(\.propertiesPanel, canAddProperty ? properties : nil)
        .focusedSceneValue(\.noteFolding, canFold ? folding : nil)
        .onAppear {
            propertySettings.readFiles()
            #if DEBUG
            EditorDriver.properties = properties
            EditorDriver.folding = folding
            #endif
        }
        // A change anywhere in the vault can bring a property name to suggest, or change a property's type.
        .task(id: vault.indexGeneration) {
            await propertySettings.reload(from: vault)
        }
        .background(Color(nsColor: .textBackgroundColor))
        .safeAreaInset(edge: .top) {
            if note.hasConflict {
                ConflictBanner(note: note)
            } else if let saveError = note.saveError {
                Label("Couldn't save: \(saveError)", systemImage: "exclamationmark.triangle.fill")
                    .padding(12)
                    .glassEffect(in: .rect(cornerRadius: 14))
                    .padding(.horizontal)
            }
        }
        // The panel's link pills resolve from where the note is now.
        .onChange(of: note.item.path) {
            properties.notePath = note.item.path
            properties.suggester?.notePath = note.item.path
        }
    }

    /// Edit › Add Property works where the panel shows: in reading view and the visual editor, when the vault
    /// shows properties.
    private var canAddProperty: Bool {
        propertySettings.display == .visible && (vault.mode == .reading || !vault.showsMarkdownSource)
    }

    /// The source editor shows the note's text as it is, with nothing folded.
    private var canFold: Bool {
        vault.mode == .reading || !vault.showsMarkdownSource
    }

    private var hasBanner: Bool {
        note.hasConflict || note.saveError != nil
    }

    private var selection: NSRange? {
        guard let pending = vault.pendingSelection, pending.path == note.item.path else { return nil }
        return pending.range
    }

    private func clearSelection() {
        if vault.pendingSelection?.path == note.item.path {
            vault.pendingSelection = nil
        }
    }

    /// Where a link to this note asked it to show.
    private var anchor: EditorAnchor? {
        guard let anchor = vault.pendingAnchor, anchor.path == note.item.path else { return nil }
        return EditorAnchor(anchor, in: note.text)
    }

    /// The source editor puts the caret at an anchor without selecting it, so typing can't replace it.
    private var anchorCaret: NSRange? {
        guard let anchor, anchor.place == nil else { return nil }
        return NSRange(location: anchor.range?.location ?? 0, length: 0)
    }

    private func clearAnchor() {
        if vault.pendingAnchor?.path == note.item.path {
            vault.pendingAnchor = nil
        }
    }

    private var takesFocus: Bool {
        vault.pendingFocus == note.item.path
    }

    /// Obsidian's inline title, while the vault's Show inline title setting is on. It renames the note it was
    /// made for, as the note was when editing the title began.
    private var inlineTitle: InlineTitle? {
        guard vault.config.app.showInlineTitle else { return nil }
        let item = note.item
        return InlineTitle(
            name: FileOperations.editableName(of: item),
            problem: { [vault] name in vault.renameProblem(item, to: name) },
            rename: { [vault] name in Task { await vault.rename(item, to: name) } },
            takesFocus: vault.pendingTitleFocus == item.path,
            onFocus: { [vault] in
                if vault.pendingTitleFocus == item.path {
                    vault.pendingTitleFocus = nil
                }
            },
            isRenameRequested: vault.pendingTitleRename == item.path,
            onRenameRequest: { [vault] tookKeyboard in
                guard vault.pendingTitleRename == item.path else { return }
                vault.pendingTitleRename = nil
                // Scrolled down, Obsidian renames in the view's header instead.
                if !tookKeyboard { vault.isRenamingTitle = true }
            }
        )
    }

    private func clearFocus() {
        if vault.pendingFocus == note.item.path {
            vault.pendingFocus = nil
        }
    }
}

/// Floats over the note when it changed on disk while it had unsaved edits.
private struct ConflictBanner: View {
    let note: NoteSession

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text("This note changed outside the app while you were editing it.")
            Spacer()
            Button("Use Version on Disk") { note.useVersionOnDisk() }
            Button("Keep Mine") { note.keepMyVersion() }
                .buttonStyle(.borderedProminent)
        }
        .padding(12)
        .glassEffect(in: .rect(cornerRadius: 16))
        .padding(.horizontal)
        .padding(.top, 8)
    }
}

struct AttachmentView: View {
    let item: VaultItem
    let vault: VaultModel

    var body: some View {
        // A new file gets new viewer state, rather than the page or playback of the one before.
        Group {
            switch EmbedKind(file: item) {
            case .pdf:
                PDFPane(item: item, vault: vault)
            case .video, .audio:
                MediaPane(item: item, vault: vault)
            case .image:
                image
            // Beyond Obsidian's list, the system can show images like HEIC and TIFF.
            case .other where UTType(filenameExtension: item.url.pathExtension)?.conforms(to: .image) == true:
                image
            default:
                AttachmentUnavailableView(item: item)
            }
        }
        .id(item.path)
    }

    @ViewBuilder
    private var image: some View {
        if let image = NSImage(contentsOf: item.url) {
            ScrollView {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: image.size.width)
                    .padding(32)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollsWithKeyboard(takingFocusFor: item.path, in: vault)
        } else {
            AttachmentUnavailableView(item: item, message: "This image can't be shown. It may be damaged, or in a format the system can't read.")
        }
    }
}
