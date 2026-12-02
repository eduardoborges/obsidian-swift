#if DEBUG
import AppKit
import VaultKit

/// Development only: replays edits on the visual editor from inside the app, through the text view's own
/// methods, so typing and autosave can be checked without sending keystrokes to the screen.
///
/// `OS_DRIVE` holds steps separated by `|`: `after=TEXT` puts the caret after the first `TEXT`,
/// `select=TEXT` selects it, `type=TEXT` types it one character at a time, `toggle=TEXT` clicks the
/// checkbox on the line holding `TEXT`, `link=TEXT` prints the link and color on `TEXT` without clicking,
/// `compose=´é` types `é`
/// through marked text the way a dead key does. The first character goes in as marked text and the rest commits it,
/// so `compose=""` is a dead-key quote and `compose=""t` is the quote followed by a letter it doesn't combine with.
/// `abandon=´` starts a composition and ends it without typing (as a click does), `mark=´` starts a composition and leaves it open until `unmark` ends it, so other
/// steps can look at the editor in the middle of one, `wait=SECONDS` pauses (long enough and autosave runs), `walk` steps the
/// caret through every position and counts the ones that land inside hidden markers, `bench=LINES`
/// times a keystroke on a note that long, `dump=TEXT` prints the layout around `TEXT`, `scrollto=TEXT` scrolls the
/// note until the line holding the first `TEXT` is near the top, without moving the caret, `restyled` checks that
/// the editor's styling matches a restyle of the whole note from scratch, and `newline`, `backspace`, `tab`,
/// `backtab`, `undo`, `redo`, `selectall` do what they say. `undostate` prints the editor's next Undo, the caret,
/// and the selection's length when text is selected, and which text view it is, as after a rename updates links in the
/// open note or renames the note itself. `resign` takes the keyboard away from the editor, as a click in the sidebar
/// does, and `after=` and `select=` give it back. In source mode these steps work on the source editor. While the
/// steps run, a web link clicked in the editor prints `drive=open URL` instead of opening in the browser.
///
/// On an open base, `cell=NOTE/KEY/TEXT` types `TEXT` into that cell and saves it the way Enter does, and prints the
/// text the cell opened with. On a formula's cell it edits the property the formula shows, as a double-click does.
/// `check=NOTE/KEY` clicks a checkbox cell, `sum=KEY/NAME` picks the summary under a column (no `NAME`
/// removes it) and `view=INDEX` switches views. They all go through `BaseDocument`, as the table does.
/// `slowload=SECONDS` starts a reload that waits that long after reading the notes, and `value=NOTE/KEY`
/// prints what a cell shows. `bembed=NAME` points these steps at a base embedded in the note instead (see
/// `driveBases`). `formula=KEY` opens the editor on a formula column (`formula=+` on a new
/// one), `fname=TEXT` and `fexpr=TEXT` type its name and formula and print the preview, and `fsave`,
/// `fcancel` and `fclose` press Save, press Cancel and click outside the popover, and `fdelete=KEY`
/// deletes a formula. A formula here can't hold `|`. `bundo` and `bredo` run Undo and Redo on the
/// window's stack, where the base's changes go. The toolbar's views, sort, group, filter, properties, limit,
/// search, copy, CSV and New have their own steps (see `driveBaseToolbar`), and so do the table's summaries,
/// widths, cell selection and clipboard (see `driveBaseTable`), and the cards, list and kanban layouts (see
/// `driveBaseLayouts`).
///
/// `quickopen=PATH` picks that file in the open quick switcher, the way Return does, `focus` prints which
/// view has the keyboard, `key=NAME` (`up`, `down`, `left`, `right`, `pageup`, `pagedown`, `home`, `end`, `space`,
/// `return`, `escape`, `delete`, `tab`) sends that key to the window, with modifiers held as in `key=shift+up` (`shift`,
/// `opt`, `ctrl`, `cmd`), `drag=X1,Y1,X2,Y2` drags the mouse between two points of the window,
/// counted from its top left (`drag=popover:X1,Y1,X2,Y2` in the open popover instead, printing its frame, and a
/// last `,hold` keeps the button down, so a capture shows the drag in progress), and `scroll` prints the offset of every
/// scroll view that has more to show. `scroll=end` first scrolls every scroll view in every window to its end, as for
/// the bottom of the Settings window. `ptype=FIELD>TEXT` types `TEXT` into a text field of the open popover, the one
/// with that placeholder or the Nth for `#N`, and leaves it there without pressing Return. `notetext` prints the open
/// note's text as it is in memory. `endevent` ends the event the steps before it ran in, as a key press does, and waits
/// for AppKit to close that event's Undo group. An edit after it that is its own Undo step, like a pick, then undoes
/// alone. Typing still joins the typing before it, because the text view coalesces typing across events until
/// something breaks the run.
/// `windowframe=X,Y,W,H` moves and sizes the window, counted in points from the bottom left of the screen's visible
/// area, and prints its frame and that area's, both on screen. With no argument it only prints them.
///
/// `follow=TEXT` clicks the link on `TEXT`, in the editor or reading view, `followlink` runs Go › Follow Link,
/// `clicktext=TEXT` clicks text in the editor with the mouse, modifiers included, `back` and `forward` move through
/// the history, `at` prints where the window is, `top` prints the editor's top line, `wheel=DY` scrolls the note,
/// `place` prints the place the history would keep and `mode=` switches the view (see `driveNavigation`).
///
/// In reading view, `embed=NAME` clicks an embed, `replace=SOURCE>TARGET` changes an embedded file and
/// `embeds` prints File › Embedded Files. `embedsmenu` prints that menu as the menu bar shows it, in the editor
/// too, and `menuitem=TITLE` whether a menu bar item is enabled (see `driveEmbeds`). `transclusions` prints each
/// embedded note on screen, in either view, and `queries` each ```query block's results (see `driveTransclusions`).
///
/// In the editor, `widgets` prints where each embed's widget is and whether it shows, and `pick=NAME` and
/// `pickopen=NAME` click and double-click one (see `driveWidgets`).
///
/// In the editor's tables, `tables` prints each grid, `tcell=R,C` edits a cell, `tclick=R,C` clicks one, `ttype=TEXT`
/// types into the cell, `tkey=tab` moves on, `taction=addRowBelow` runs a row or column action, `tinsert` runs
/// Format › Insert Table, `twheel=DX,DY` scrolls over the table and `tlink=R,C` clicks a link in a cell (see
/// `driveTables`).
///
/// On an open canvas, `canvas=ACTION` zooms, pans, selects, clicks and opens cards (see `driveCanvas`).
///
/// `rename=PATH>NAME`, `move=PATH>FOLDER`, `delete=PATH` and `newfolder` change files the way the File menu does,
/// `deletepicked`, `movepicked=FOLDER` and `groupselection` do it for the rows picked in the sidebar, and further
/// steps answer the questions they ask (see `driveFiles`). `renaming` prints where File › Rename sent a rename, and
/// `renaming=list` runs it as the file list would (see `driveRename`).
///
/// On a note's properties panel, in either view, `props`, `prop=KEY/TEXT`, `propadd=KEY` and the other `prop…` steps
/// read and edit properties, and `menukey=;` prints the menu items ⌘; reaches (see `driveProperties`).
///
/// With a PDF, video or audio file on screen, alone or embedded, `pdf=ACTION` and `media=ACTION` work its
/// toolbar or player and print its state (see `driveMedia`).
///
/// `uri=LINK`, `incoming=LINK` and `route=LINK` run `obsidian://` links, and `daily` and `unique` make today's daily
/// note and a unique note (see `driveURI`). `templates`, `template=NAME`, `insertdate` and `inserttime` work the
/// Templates plugin's commands at the caret, which `caretafter=TEXT` can also place in the source editor (see
/// `driveTemplates`).
///
/// `paste=PATH`, `pasteimage=PATH` and `dropin=PATH` paste or drop a file into the note at the caret, as the
/// Finder's Copy, a screenshot and a drag from the Finder or the sidebar do, and `dropimage=PATH`, `dropwebimage=PATH`
/// and `droppromise=PATH` drop a picture or another app's promised file (see `driveAttachments`).
/// `pastehtml=PATH` and `pasteplain=PATH` paste a web page's HTML with Edit › Paste and with Paste as Plain Text, and
/// `editmenu` prints the Edit menu's shortcuts (see `drivePaste`). `block=up`, `block=down` and `block=duplicate` move
/// or duplicate the caret's lines, `blockkey=up` and `blockkey=down` run what ⇧⌘↑ and ⇧⌘↓ reach in the menu bar, and
/// `pastestring=TEXT`, `pastelink=URL` and `pastelinkplain=URL` paste from a private pasteboard (see `driveBlocks`). `droptext=TEXT`, `dropurl=URL`, `drophtml=PATH` and
/// the other drop steps drop text from another app, and `dragto=TEXT` drags the selection to the first `TEXT` (see `driveDrops`).
///
/// After typing `[[` or `#`, in either editor or in a property's field, `suggest` prints the link or tag
/// suggestions, `suggestpick=N` picks one and `suggesthover=N` hovers over one. `ftype=TEXT` types into the field
/// that has the keyboard, as after `propfocus=KEY`, and `scrollby=POINTS` scrolls the note (see `driveSuggestions`).
/// `key=tab` sends Tab too. The same steps work the `/` menu after `type=/`.
///
/// `palette=open` opens the command palette as ⌘P does, and `palette=type:TEXT`, `palette=rows`, `palette=run:N` and
/// the other `palette=` steps work it (see `drivePalette`).
///
/// `explorer`, `sort=ORDER`, `filter=TEXT`, `newnote`, `duplicate=PATH`, `setting=KEY>VALUE`, `viewstate` and the
/// other explorer steps work the sidebar's file explorer, its menus and the Settings window, and `cmdclick=PATH`,
/// `rowpick=PATH`, `rowmenu=PATH` and `dragrows=PATH>FOLDER` pick its rows and act on them (see `driveExplorer`).
///
/// `rtoggle=TEXT` clicks the checkbox of the task holding `TEXT` in reading view, `line=TEXT` prints the line
/// holding `TEXT` and the selection, `format=NAME` runs a Format menu command, `find=NAME` an Edit › Find command
/// in the editor or in reading view, `cmdkey=KEYS` presses a ⌘ shortcut and `pasteboard` prints the pasteboard (see
/// `driveFormatting`).
///
/// `fold=TEXT`, `foldcmd=NAME` and `folds` fold lines and print the folds, in the editor or reading view,
/// `callouttype=NAME>TEXT` changes a callout's type and `gutter=numbers` turns on the line numbers (see
/// `driveFolding`).
///
/// `renders` waits for formulas and Mermaid diagrams to render and prints them, `diagramlinks` prints the nodes that
/// link to notes and `diagramfollow=TARGET` opens one (see `driveRendering`).
///
/// `codecolors=TEXT` prints the colors of a line of code in the editor, and `footnote=TEXT` clicks a footnote label
/// and prints what it selected (see `driveSyntax`).
///
/// `pane=NAME` opens the inspector on a side pane, and the outline, outgoing links, tags and properties panes and the
/// page preview have steps that print what they show and act on it (see `drivePanes`).
///
/// `fontsize`, `fontsize=N`, `fontat=TEXT` and `zoomkey=in` print and change the font size and the note zoom, as the
/// Settings window and the View menu do (see `driveAppearance`).
/// `searchresults=QUERY` prints what the sidebar's search finds, and `searchopen=QUERY>PATH>N` opens one of the lines
/// it found. `backlinks` prints the open file's linked mentions and `backlinkopen=PATH>N` opens one (see `driveSearch`).
///
/// `returnmenu` prints the menu items ⌘↩ reaches (see `driveNotion`).
enum EditorDriver {
    static weak var textView: LiveTextView?
    /// The source editor, which the text steps use in source mode.
    static weak var sourceTextView: MarkdownTextView?
    /// The editor's page preview, which the `preview` steps hover.
    static weak var pagePreview: EditorPagePreview?
    static weak var vault: VaultModel?
    /// Reading view's writer, which its checkboxes toggle tasks through.
    static weak var readingWriter: ReadingPropertyWriter?
    /// Gets the web links clicked in the editor while the driver runs, so the browser never opens.
    static var openWebLink: ((URL) -> Void)?

    /// Brings every menu bar item up to date, as AppKit does right before it shows a menu. SwiftUI fills its items in
    /// only then, and an app that is never active, as under scripts/snapshot.sh, never shows one.
    static func refreshMenuBar() {
        func refresh(_ menu: NSMenu) {
            menu.delegate?.menuNeedsUpdate?(menu)
            for case let submenu? in menu.items.map(\.submenu) {
                refresh(submenu)
            }
        }
        if let menu = NSApp.mainMenu {
            refresh(menu)
        }
    }

    static func run(_ script: String) async {
        openWebLink = { print("drive=open \($0.absoluteString)") }
        for step in script.split(separator: "|").map(String.init) {
            let (command, argument) = split(step)
            if command == "wait" {
                try? await Task.sleep(for: .seconds(Double(argument) ?? 1))
                continue
            }
            if command == "quickopen" {
                guard let vault, let item = vault.tree.item(atPath: argument) else {
                    print("drive=error no file: \(argument)")
                    return
                }
                // The panel closes itself before it opens the file.
                vault.isShowingQuickOpen = false
                vault.openFromQuickOpen(item)
                continue
            }
            if command == "togglemode" {
                vault?.toggleMode()
                continue
            }
            // The Undo stack of the window, which reading view has without a text view. `wundo=undo` runs Edit › Undo.
            if command == "wundo" {
                let undoManager = NSApp.windows.first(where: \.isVisible)?.undoManager
                if argument == "undo" { undoManager?.undo() }
                print("drive=wundo undo=\(undoManager?.canUndo == true ? undoManager?.undoActionName ?? "" : "none") redo=\(undoManager?.canRedo == true ? undoManager?.redoActionName ?? "" : "none")")
                continue
            }
            if command == "windowframe" {
                guard let window = textView?.window ?? NSApp.windows.first(where: \.isVisible) else {
                    print("drive=error no window")
                    return
                }
                let screen = window.screen?.visibleFrame ?? .zero
                let values = argument.split(separator: ",").compactMap { Double($0) }
                if values.count == 4 {
                    window.setFrame(NSRect(x: screen.minX + values[0], y: screen.minY + values[1], width: values[2], height: values[3]), display: true)
                    // The editor lays out again for the new size.
                    try? await Task.sleep(for: .milliseconds(300))
                }
                func describe(_ rect: NSRect) -> String {
                    "\(Int(rect.minX)),\(Int(rect.minY)) \(Int(rect.width))x\(Int(rect.height))"
                }
                print("drive=windowframe window=\(describe(window.frame)) screen=\(describe(screen))")
                continue
            }
            if command == "key" {
                let keys: [String: (code: UInt16, characters: String)] = [
                    "up": (126, String(UnicodeScalar(NSUpArrowFunctionKey)!)),
                    "down": (125, String(UnicodeScalar(NSDownArrowFunctionKey)!)),
                    "right": (124, String(UnicodeScalar(NSRightArrowFunctionKey)!)),
                    "pageup": (116, String(UnicodeScalar(NSPageUpFunctionKey)!)),
                    "pagedown": (121, String(UnicodeScalar(NSPageDownFunctionKey)!)),
                    "home": (115, String(UnicodeScalar(NSHomeFunctionKey)!)),
                    "end": (119, String(UnicodeScalar(NSEndFunctionKey)!)),
                    "space": (49, " "),
                    "return": (36, "\r"),
                    "left": (123, String(UnicodeScalar(NSLeftArrowFunctionKey)!)),
                    "escape": (53, "\u{1b}"),
                    "delete": (51, "\u{7f}"),
                    "tab": (48, "\t"),
                ]
                // `shift+up`, `opt+down` or `cmd+shift+left` hold those modifiers down for the key.
                let parts = argument.split(separator: "+").map(String.init)
                let flags: [String: NSEvent.ModifierFlags] = ["shift": .shift, "opt": .option, "ctrl": .control, "cmd": .command]
                let held = parts.dropLast().map { flags[$0] }
                // The suggestion list never takes the keyboard, so a key goes to the window under it, as typing does.
                guard let name = parts.last, let key = keys[name], !held.contains(nil),
                      let window = NSApp.windows.first(where: { $0.isVisible && !($0 is SuggestionPanel) }) else {
                    print("drive=error no key: \(argument)")
                    return
                }
                var modifiers = NSEvent.ModifierFlags(held.compactMap { $0 })
                // AppKit sets these flags on arrow keys and the other function keys.
                if let scalar = key.characters.unicodeScalars.first, (0xF700...0xF8FF).contains(scalar.value) {
                    modifiers.insert(.function)
                    if scalar.value <= 0xF703 { modifiers.insert(.numericPad) }
                }
                for type in [NSEvent.EventType.keyDown, .keyUp] {
                    if let event = NSEvent.keyEvent(
                        with: type, location: .zero, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime,
                        windowNumber: window.windowNumber, context: nil, characters: key.characters,
                        charactersIgnoringModifiers: key.characters, isARepeat: false, keyCode: key.code
                    ) {
                        window.sendEvent(event)
                    }
                }
                try? await Task.sleep(for: .milliseconds(400))
                continue
            }
            if command == "drag" {
                let inPopover = argument.hasPrefix("popover:")
                let holds = argument.hasSuffix(",hold")
                let numbers = argument.dropFirst(inPopover ? 8 : 0).split(separator: ",").compactMap { Double($0) }
                let target = NSApp.windows.first { $0.isVisible && (!inPopover || String(describing: type(of: $0)).contains("Popover")) }
                guard numbers.count == 4, let window = target else {
                    print("drive=error bad drag: \(argument)")
                    return
                }
                if inPopover { print("drive=drag popover frame=\(window.frame) content=\(window.contentView?.frame ?? .zero)") }
                let height = window.contentView?.frame.height ?? 0
                let start = NSPoint(x: numbers[0], y: height - numbers[1])
                let end = NSPoint(x: numbers[2], y: height - numbers[3])
                var steps: [(NSEvent.EventType, NSPoint)] = [(.leftMouseDown, start)]
                for step in 1...10 {
                    let progress = Double(step) / 10
                    steps.append((.leftMouseDragged, NSPoint(x: start.x + (end.x - start.x) * progress, y: start.y + (end.y - start.y) * progress)))
                }
                if !holds { steps.append((.leftMouseUp, end)) }
                var events = steps.compactMap { type, point in
                    NSEvent.mouseEvent(
                        with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                        windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
                    )
                }
                // A view that tracks the mouse itself, as a text view does while selecting, reads the rest of the drag
                // from the event queue, so the rest goes there before the press. Other views get it from the queue once
                // the press returns.
                let press = events.removeFirst()
                for event in events {
                    NSApp.postEvent(event, atStart: false)
                }
                // The window is never key under scripts/snapshot.sh. It would treat the press as the click that activates
                // it, and a view that doesn't accept that click, like the editor, would never get it. So the press goes
                // straight to that view, as it would in a key window.
                let content = window.contentView
                let hit = content?.hitTest(content?.superview?.convert(start, from: nil) ?? start)
                if !window.isKeyWindow, let hit, !hit.acceptsFirstMouse(for: press) {
                    if hit.acceptsFirstResponder {
                        window.makeFirstResponder(hit)
                    }
                    hit.mouseDown(with: press)
                } else {
                    window.sendEvent(press)
                }
                try? await Task.sleep(for: .milliseconds(500))
                continue
            }
            if command == "scroll" {
                let window = NSApp.windows.first(where: \.isVisible)
                func scrollViews(in view: NSView) -> [NSScrollView] {
                    ((view as? NSScrollView).map { [$0] } ?? []) + view.subviews.flatMap(scrollViews)
                }
                if argument == "end" {
                    for case let content? in NSApp.windows.filter(\.isVisible).map(\.contentView) {
                        for scrollView in scrollViews(in: content) {
                            scrollView.documentView?.scroll(NSPoint(x: 0, y: scrollView.documentView?.isFlipped == true ? CGFloat.greatestFiniteMagnitude : 0))
                        }
                    }
                    try? await Task.sleep(for: .milliseconds(300))
                }
                let scrollable = (window?.contentView).map(scrollViews)?.filter { scrollView in
                    let document = scrollView.documentView?.frame.size ?? .zero
                    let clip = scrollView.contentView.bounds.size
                    return document.height > clip.height + 1 || document.width > clip.width + 1
                } ?? []
                let offsets = scrollable.map { scrollView in
                    let origin = scrollView.contentView.bounds.origin
                    return "\(type(of: scrollView))@\(Int(scrollView.frame.minX)):\(Int(origin.x)),\(Int(origin.y))"
                }
                print("drive=scroll \(offsets.joined(separator: " "))")
                continue
            }
            if command == "focus" {
                let window = NSApp.windows.first(where: \.isVisible)
                let responder = window?.firstResponder
                let owner = (responder as? NSTextView)?.isFieldEditor == true ? (responder as? NSTextView)?.delegate as AnyObject? : responder
                let isEditor = owner != nil && owner === textView && textView?.window === window
                print("drive=focus \(owner.map { String(describing: type(of: $0)) } ?? "none") editor=\(isEditor)")
                continue
            }
            if command == "ptype" {
                guard await typeInPopover(argument) else { return }
                continue
            }
            if command == "notetext" {
                print("drive=notetext \((vault?.openNote?.text ?? "none").debugDescription)")
                continue
            }
            if command == "endevent" {
                await endEvent()
                continue
            }
            if ["cell", "check", "sum", "view", "slowload", "value", "formula", "fname", "fexpr", "fsave", "fcancel", "fclose", "fdelete", "bundo", "bredo"].contains(command) {
                guard await editBase(command, argument) else { return }
                continue
            }
            if baseLayoutSteps.contains(command) {
                guard await driveBaseLayouts(command, argument) else { return }
                continue
            }
            if baseTableSteps.contains(command) {
                guard await driveBaseTable(command, argument) else { return }
                continue
            }
            if baseToolbarSteps.contains(command) {
                guard await driveBaseToolbar(command, argument) else { return }
                continue
            }
            if ["bembeds", "bembed", "insertbase"].contains(command) {
                guard await driveBases(command, argument) else { return }
                continue
            }
            if ["follow", "followlink", "clicktext", "back", "forward", "top", "at", "wheel", "place", "mode"].contains(command) {
                guard await driveNavigation(command, argument) else { return }
                continue
            }
            if ["props", "prop", "propitem", "propdrop", "propadd", "propnew", "propremove", "proprename", "proptype", "propfocus", "propfollow", "menukey"].contains(command) {
                // The panel's controls act inside a click or a key press, so each edit is its own Edit › Undo step.
                await endEvent()
                guard driveProperties(command, argument) else { return }
                await endEvent()
                // The panel and the editor catch up on the next turns.
                try? await Task.sleep(for: .milliseconds(150))
                continue
            }
            if command == "canvas" {
                guard await driveCanvas(argument) else { return }
                continue
            }
            if ["rename", "move", "delete", "newfolder", "confirmdelete", "links", "renamerow", "renametitle", "moveto", "drop", "deletepicked", "movepicked", "groupselection"].contains(command) {
                guard await driveFiles(command, argument) else { return }
                continue
            }
            if ["templates", "template", "insertdate", "inserttime", "caretafter"].contains(command) {
                guard await driveTemplates(command, argument) else { return }
                continue
            }
            if ["uri", "incoming", "route", "daily", "unique"].contains(command) {
                guard await driveURI(command, argument) else { return }
                continue
            }
            if explorerSteps.contains(command) {
                guard await driveExplorer(command, argument) else { return }
                continue
            }
            if foldingSteps.contains(command) {
                guard await driveFolding(command, argument) else { return }
                continue
            }
            if formattingSteps.contains(command) {
                guard await driveFormatting(command, argument) else { return }
                continue
            }
            if command == "palette" {
                guard await drivePalette(argument) else { return }
                continue
            }
            if ["suggest", "suggestpick", "suggesthover", "ftype", "scrollby"].contains(command) {
                guard await driveSuggestions(command, argument) else { return }
                continue
            }
            if attachmentSteps.contains(command) {
                guard await driveAttachments(command, argument) else { return }
                continue
            }
            if pasteSteps.contains(command) {
                guard await drivePaste(command, argument) else { return }
                continue
            }
            if blockSteps.contains(command) {
                guard await driveBlocks(command, argument) else { return }
                continue
            }
            if dropSteps.contains(command) {
                guard await driveDrops(command, argument) else { return }
                continue
            }
            if syntaxSteps.contains(command) {
                guard await driveSyntax(command, argument) else { return }
                continue
            }
            if ["renders", "diagramlinks", "diagramfollow"].contains(command) {
                guard await driveRendering(command, argument) else { return }
                continue
            }
            if paneSteps.contains(command) {
                guard await drivePanes(command, argument) else { return }
                continue
            }
            if appearanceSteps.contains(command) {
                guard await driveAppearance(command, argument) else { return }
                continue
            }
            if searchSteps.contains(command) {
                guard await driveSearch(command, argument) else { return }
                continue
            }
            if notionSteps.contains(command) {
                guard await driveNotion(command, argument) else { return }
                continue
            }
            if renameSteps.contains(command) {
                guard await driveRename(command, argument) else { return }
                continue
            }
            if command == "pdf" || command == "media" {
                guard await driveMedia(command, argument) else { return }
                continue
            }
            if command == "transclusions" || command == "queries" {
                guard await driveTransclusions(command) else { return }
                continue
            }
            if ["embed", "replace", "embeds", "embedsmenu", "menuitem"].contains(command) {
                guard driveEmbeds(command, argument) else { return }
                continue
            }
            if ["tables", "ttable", "tcell", "tclick", "tlinks", "tlink", "ttype", "tkey", "taction", "tmenu", "tinsert", "tsource", "tsave", "tedit", "twheel", "tswipe", "tscrollbar"].contains(command) {
                // The grid lays out and its field takes the keyboard a turn or two after an edit.
                try? await Task.sleep(for: .milliseconds(250))
                guard driveTables(command, argument) else { return }
                continue
            }
            if ["widgets", "pick", "pickopen", "wtype", "wmenu", "target", "axwidgets"].contains(command) {
                // Widgets move once layout is done, a turn after an edit or a caret move.
                try? await Task.sleep(for: .milliseconds(150))
                guard driveWidgets(command, argument) else { return }
                continue
            }
            guard let textView = editor else {
                print("drive=error no editor")
                return
            }
            let text = textView.string as NSString

            switch command {
            case "after", "select":
                let found = text.range(of: argument)
                guard found.location != NSNotFound else {
                    print("drive=error not found: \(argument)")
                    return
                }
                textView.window?.makeFirstResponder(textView)
                textView.setSelectedRange(command == "after" ? NSRange(location: NSMaxRange(found), length: 0) : found)
            case "type":
                for character in argument {
                    textView.insertText(String(character), replacementRange: NSRange(location: NSNotFound, length: 0))
                    // Lets the shortcut rules, which run on the next turn of the main queue, catch up.
                    try? await Task.sleep(for: .milliseconds(30))
                }
            case "toggle":
                let found = text.range(of: argument)
                guard found.location != NSNotFound else {
                    print("drive=error not found: \(argument)")
                    return
                }
                (textView as? LiveTextView)?.onToggleTask?(found.location)
            case "compose":
                guard let marked = argument.first, argument.count > 1 else { return }
                textView.setMarkedText(String(marked), selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
                try? await Task.sleep(for: .milliseconds(80))
                textView.insertText(String(argument.dropFirst()), replacementRange: NSRange(location: NSNotFound, length: 0))
            case "mark":
                textView.setMarkedText(argument, selectedRange: NSRange(location: (argument as NSString).length, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
            case "unmark":
                textView.unmarkText()
            case "abandon":
                textView.setMarkedText(argument, selectedRange: NSRange(location: (argument as NSString).length, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
                try? await Task.sleep(for: .milliseconds(80))
                textView.unmarkText()
            case "link":
                let found = text.range(of: argument)
                guard found.location != NSNotFound, let storage = textView.textStorage else {
                    print("drive=error not found: \(argument)")
                    return
                }
                let link = storage.attribute(.link, at: found.location, effectiveRange: nil)
                // Only system colors have a name; asking another color for one raises.
                let color = (storage.attribute(.foregroundColor, at: found.location, effectiveRange: nil) as? NSColor)
                    .map { $0.type == .catalog ? $0.colorNameComponent : "\($0)" } ?? "none"
                print("drive=link \(argument): \(link.map { "\($0)" } ?? "none"), color \(color)")
            case "bench":
                await bench(lines: Int(argument) ?? 5000, in: textView)
            case "walk":
                let before = textView.string
                let markers = LivePreview.analyze(before).hidden.filter { $0.revealRange == nil || $0.isLineMarker }
                var stuck = 0
                // Syntax that never shows can't hold the caret, and a list, heading or quote marker shows once it does.
                func check() {
                    let caret = textView.selectedRange().location
                    let isStuck = markers.contains { marker in
                        marker.range.location <= caret && caret < NSMaxRange(marker.range)
                            && (marker.revealRange == nil || textView.textStorage?.attribute(.liveHidden, at: marker.range.location, effectiveRange: nil) != nil)
                    }
                    if isStuck { stuck += 1 }
                }
                // As in typing, so the markers show around the caret.
                textView.window?.makeFirstResponder(textView)
                for location in 0...(before as NSString).length {
                    textView.setSelectedRange(NSRange(location: location, length: 0))
                    check()
                }
                for _ in 0...(before as NSString).length {
                    textView.moveLeft(nil)
                    check()
                }
                print("drive=walk text \(textView.string == before ? "unchanged" : "CHANGED"), caret inside a marker \(stuck) times")
            case "dump":
                dump(around: argument, in: textView)
            case "scrollto":
                let found = text.range(of: argument)
                guard found.location != NSNotFound, let layout = textView.layoutManager, let container = textView.textContainer,
                      let clipView = textView.enclosingScrollView?.contentView else {
                    print("drive=error not found: \(argument)")
                    return
                }
                // Widgets above the line can change height once they show, so it scrolls again after they settle.
                var top: CGFloat = 0
                for _ in 0..<3 {
                    layout.ensureLayout(for: container)
                    let line = layout.lineFragmentRect(forGlyphAt: layout.glyphIndexForCharacter(at: found.location), effectiveRange: nil)
                    // The toolbar covers the top of the note.
                    let lineTop = textView.convert(NSPoint(x: 0, y: line.minY + textView.textContainerOrigin.y), to: clipView).y
                    top = lineTop - clipView.contentInsets.top - 20
                    clipView.scroll(to: NSPoint(x: clipView.bounds.minX, y: top))
                    textView.enclosingScrollView?.reflectScrolledClipView(clipView)
                    try? await Task.sleep(for: .milliseconds(150))
                }
                print("drive=scrollto \(Int(top))")
            case "restyled":
                let mismatch = (textView.delegate as? VisualEditor.Coordinator)?.styleMismatch()
                print("drive=restyled \(mismatch.map { "differs \($0)" } ?? "same")")
            case "newline": textView.doCommand(by: #selector(NSResponder.insertNewline(_:)))
            case "backspace": textView.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
            case "tab": textView.doCommand(by: #selector(NSResponder.insertTab(_:)))
            case "backtab": textView.doCommand(by: #selector(NSResponder.insertBacktab(_:)))
            case "undo": textView.undoManager?.undo()
            case "redo": textView.undoManager?.redo()
            case "selectall": textView.selectAll(nil)
            case "resign": textView.window?.makeFirstResponder(nil)
            case "undostate":
                let undoManager = textView.undoManager
                let selection = textView.selectedRange()
                let selected = selection.length > 0 ? " selected=\(selection.length)" : ""
                print("drive=undostate undo=\(undoManager?.canUndo == true ? undoManager?.undoActionName ?? "" : "none") caret=\(selection.location)\(selected) editor=\(Unmanaged.passUnretained(textView).toOpaque())")
            default:
                print("drive=error unknown step: \(step)")
                return
            }
            try? await Task.sleep(for: .milliseconds(80))
        }
        print("drive=caret \(editor?.selectedRange().location ?? -1)")
    }

    /// The editor the text steps work on: the visual editor, or the source editor in source mode.
    private static var editor: MarkdownTextView? {
        let editors: [MarkdownTextView?] = [textView, sourceTextView]
        return editors.lazy.compactMap { $0 }.first { $0.window != nil }
    }

    /// Fills the editor with a long note, then times a few keystrokes in the middle of it.
    private static func bench(lines: Int, in textView: NSTextView) async {
        let block = "## Section\nSome **bold** text with a [[Link]] and #tag.\n- [ ] a task\n- item with `code`\n\n"
        let note = String(repeating: block, count: max(lines / 5, 1))
        let whole = NSRange(location: 0, length: (textView.string as NSString).length)
        textView.setSelectedRange(whole)
        textView.insertText(note, replacementRange: whole)
        try? await Task.sleep(for: .milliseconds(200))

        textView.setSelectedRange(NSRange(location: (note as NSString).length / 2, length: 0))
        let clock = ContinuousClock()
        var timings: [Duration] = []
        for _ in 0..<5 {
            timings.append(clock.measure { textView.insertText("x", replacementRange: NSRange(location: NSNotFound, length: 0)) })
        }
        func milliseconds(_ durations: [Duration]) -> String {
            durations.map { String(format: "%.1f", Double($0.components.attoseconds) / 1e15 + Double($0.components.seconds) * 1000) }
                .joined(separator: " ")
        }
        print("drive=bench \(lines) lines, keystroke ms: \(milliseconds(timings))")

        // Enter and Backspace run the editing rules on top of the edit, so they get their own timing:
        // Enter at the end of a list item, then Backspace right after the new item's marker.
        try? await Task.sleep(for: .milliseconds(400))
        let text = textView.string as NSString
        let item = text.range(of: "- item with `code`", options: [], range: NSRange(location: text.length / 2, length: text.length / 2))
        textView.setSelectedRange(NSRange(location: NSMaxRange(item), length: 0))
        let enter = clock.measure { textView.doCommand(by: #selector(NSResponder.insertNewline(_:))) }
        try? await Task.sleep(for: .milliseconds(400))
        let backspace = clock.measure { textView.doCommand(by: #selector(NSResponder.deleteBackward(_:))) }
        print("drive=bench \(lines) lines, enter ms: \(milliseconds([enter])), backspace after a marker ms: \(milliseconds([backspace]))")
    }

    /// Prints how each character of the line holding `TEXT` was laid out.
    private static func dump(around argument: String, in textView: NSTextView) {
        guard let layout = textView.layoutManager, let storage = textView.textStorage else { return }
        let text = storage.string as NSString
        let found = text.range(of: argument)
        // The line before too, since hidden lines above can change where this one starts.
        let start = max(found.location - 5, 0)
        let line = text.lineRange(for: NSRange(location: start, length: min(NSMaxRange(found), text.length) - start))
        print("drive=selection \(textView.selectedRange())")
        for index in line.location..<NSMaxRange(line) {
            let glyph = layout.glyphIndexForCharacter(at: index)
            let hidden = storage.attribute(.liveHidden, at: index, effectiveRange: nil) != nil
            var fragmentGlyphs = NSRange()
            let fragment = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: &fragmentGlyphs)
            let used = layout.lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: nil)
            let character = text.substring(with: NSRange(location: index, length: 1)).debugDescription
            print("drive=\(index) \(character) hidden=\(hidden) glyph=\(glyph) property=\(layout.propertyForGlyph(at: glyph).rawValue) x=\(layout.location(forGlyphAt: glyph).x) line=\(fragment.minY)/\(fragment.height) used=\(used.width)x\(used.height) glyphs=\(fragmentGlyphs)")
        }
    }

    private static func editBase(_ command: String, _ argument: String) async -> Bool {
        guard let document = baseTarget ?? vault?.openBase else {
            print("drive=error no base")
            return false
        }
        // The table loads in the background when the base opens.
        for _ in 0..<50 where document.table == nil {
            try? await Task.sleep(for: .milliseconds(100))
        }
        let parts = argument.split(separator: "/", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
        switch command {
        case "view":
            document.viewIndex = Int(argument) ?? 0
            return true
        case "slowload":
            document.debugLoadDelay = .seconds(Double(argument) ?? 1)
            Task {
                await document.load()
                document.debugLoadDelay = .zero
            }
            // Gives the load time to read the notes before the next step edits one.
            try? await Task.sleep(for: .milliseconds(300))
            return true
        case "value":
            let row = document.table?.rows.first { $0.item.name == parts[0] }
            let index = document.table?.columns.firstIndex { $0.key == parts.last }
            print("drive=value \(argument) = \(row.flatMap { row in index.map { row.cells[$0].editingText } } ?? "no cell")")
            return true
        case "sum":
            document.setSummary(parts.count > 1 && !parts[1].isEmpty ? parts[1] : nil, forColumn: parts[0])
            if let error = document.editError {
                print("drive=edit-error \(error)")
            }
            return true
        case "formula", "fname", "fexpr", "fsave", "fcancel", "fclose", "fdelete":
            editFormula(command, argument, in: document)
            return true
        case "bundo", "bredo":
            guard let undoManager = document.undoManager else {
                print("drive=error no undo manager")
                return false
            }
            if command == "bundo" { undoManager.undo() } else { undoManager.redo() }
            print("drive=undo view=\(document.viewIndex) next undo=\(undoManager.canUndo ? undoManager.undoActionName : "none") redo=\(undoManager.canRedo ? undoManager.redoActionName : "none")")
            if let error = document.editError {
                print("drive=edit-error \(error)")
            }
            return true
        default:
            break
        }
        guard parts.count >= 2, let row = document.table?.rows.first(where: { $0.item.name == parts[0] }) else {
            print("drive=error no row: \(argument)")
            return false
        }
        let cell = BaseDocument.Cell(path: row.item.path, key: parts[1])
        // A formula's cell opens on its property, as a double-click opens it.
        let isFormula = command == "cell" && cell.key.hasPrefix("formula.")
        guard isFormula || document.isEditable(cell) else {
            print("drive=error read-only: \(argument)")
            return false
        }
        if command == "check" {
            document.toggle(cell)
        } else {
            if !isFormula {
                document.beginEditing(cell)
            } else if !document.editSource(of: cell) {
                print("drive=error read-only: \(argument)")
                return false
            }
            print("drive=editing \(argument) from=\(document.draft.debugDescription)")
            document.draft = parts.count > 2 ? parts[2] : ""
            if !document.commitEdit() {
                print("drive=rejected \(argument): \(document.editError ?? "")")
            }
        }
        if let error = document.editError {
            print("drive=edit-error \(error)")
        }
        return true
    }

    private static func editFormula(_ command: String, _ argument: String, in document: BaseDocument) {
        switch command {
        case "formula": document.openFormulaEditor(argument == "+" ? .new : .formula(argument))
        case "fsave": document.saveFormula()
        case "fcancel": document.cancelFormula()
        case "fclose": document.closeFormulaEditor()
        case "fdelete": document.deleteFormula(argument)
        default:
            guard let target = document.formulaEditor, document.formulaDrafts[target] != nil else {
                print("drive=error no formula editor")
                return
            }
            let field: WritableKeyPath<BaseFormulaEdit, String> = command == "fname" ? \.name : \.expression
            document.formulaDrafts[target]?[keyPath: field] = argument
            let rows = (document.table?.rows ?? []).prefix(5).map(\.item.path)
            if let draft = document.formulaDrafts[target], let preview = document.formulaPreview(draft, rows: rows) {
                print("drive=formula problem=\(preview.problem ?? "none") values=\(preview.values.map(\.text))")
            }
        }
        print("drive=formula editor=\(document.formulaEditor.map { "\($0)" } ?? "closed") drafts=\(document.formulaDrafts.count)")
        if let error = document.editError {
            print("drive=edit-error \(error)")
        }
    }

    /// `FIELD>TEXT`: gives an editable text field of the open popover the keyboard and types `TEXT` over what it holds,
    /// without Return. `FIELD` is the field's placeholder, or `#N` for the Nth field.
    private static func typeInPopover(_ argument: String) async -> Bool {
        func fields(in view: NSView) -> [NSTextField] {
            ((view as? NSTextField).map { [$0] } ?? []) + view.subviews.flatMap(fields)
        }
        let parts = argument.split(separator: ">", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        let popover = NSApp.windows.first { $0.isVisible && String(describing: type(of: $0)).contains("Popover") }
        let found = popover?.contentView.map(fields).map { $0.filter(\.isEditable) } ?? []
        // A form's field shows its title as a label of its own, which the field doesn't know, so `#N` counts fields.
        let position = parts[0].hasPrefix("#") ? Int(parts[0].dropFirst()).map { $0 - 1 } : nil
        let match = position.map { found.indices.contains($0) ? found[$0] : nil } ?? found.first { $0.placeholderString == parts[0] }
        guard parts.count == 2, let popover, let field = match else {
            print("drive=error no popover field: \(argument) fields=\(found.map(\.stringValue))")
            return false
        }
        popover.makeFirstResponder(field)
        guard let editor = field.currentEditor() as? NSTextView else {
            print("drive=error popover field took no keyboard: \(parts[0])")
            return false
        }
        editor.selectAll(nil)
        editor.insertText(parts[1], replacementRange: editor.selectedRange())
        try? await Task.sleep(for: .milliseconds(300))
        print("drive=ptype \(parts[0]) \(field.stringValue.debugDescription)")
        return true
    }

    private static func split(_ step: String) -> (String, String) {
        guard let equals = step.firstIndex(of: "=") else { return (step, "") }
        return (String(step[..<equals]), String(step[step.index(after: equals)...]))
    }
}
#endif
