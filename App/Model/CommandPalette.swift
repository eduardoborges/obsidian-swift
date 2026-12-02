import AppKit
import VaultKit

/// Obsidian's command palette: every command in the menu bar, found by a few letters of its place in the menus and
/// run from the keyboard.
///
/// Most commands are enabled through SwiftUI's focused values and the responder chain, which follow the keyboard.
/// Once the palette's field had the keyboard, the editor's commands would turn off. So the palette reads the menu bar
/// before that, for the view that had the keyboard, and hands that view the keyboard back before it runs a command.
@Observable
final class CommandPalette {
    /// A menu bar item that runs something.
    struct Command {
        /// The titles from the menu bar down to the item, such as `["Format", "Bold"]`.
        let path: [String]
        /// The shortcut as the menu shows it, such as `⌘B`.
        let shortcut: String
        let isEnabled: Bool

        var title: String { path.joined(separator: " › ") }
    }

    /// The menu item that opens the palette, which it leaves out of its own list.
    static let menuTitle = "Command Palette…"
    /// The palette's field. A canvas card's editor lets it take the keyboard without ending the edit.
    static let fieldIdentifier = NSUserInterfaceItemIdentifier("commandPaletteField")
    private static let recentKey = "commandPaletteRecent"

    let commands: [Command]
    var query = "" {
        didSet { rank() }
    }
    /// The commands that match `query`, in the order the palette lists them.
    private(set) var matches: [CommandMatch] = []
    /// An index into `matches`, or nil when nothing matches.
    var selection: Int?
    /// The view that had the keyboard when the palette opened.
    @ObservationIgnored private(set) weak var target: NSResponder?
    @ObservationIgnored private weak var window: NSWindow?
    /// Takes the palette off the screen.
    @ObservationIgnored private let dismiss: () -> Void

    /// Reads the menu bar for whatever has the keyboard in `window` now.
    init(window: NSWindow?, dismiss: @escaping () -> Void) {
        let target = Self.keyboardOwner(in: window)
        self.window = window
        self.target = target
        self.dismiss = dismiss
        commands = NSApp.mainMenu.map { menu in
            Self.refresh(menu)
            return Self.items(in: menu, path: []).map { item, path in
                Command(path: path, shortcut: Self.shortcut(of: item), isEnabled: Self.isEnabled(item, for: target))
            }
        } ?? []
        rank()
    }

    // MARK: Picking

    func moveSelection(by offset: Int) {
        guard !matches.isEmpty else { return }
        let current = selection ?? 0
        let step = min(max(offset, -matches.count), matches.count)
        selection = min(max(current + step, 0), matches.count - 1)
    }

    /// Return runs the selected command.
    func runSelection() {
        guard let selection else {
            NSSound.beep()
            return
        }
        run(matchAt: selection)
    }

    /// Closes the palette, gives the keyboard back and runs the command listed at `index`. A command that can't run
    /// beeps and leaves the palette open.
    func run(matchAt index: Int) {
        guard matches.indices.contains(index), commands[matches[index].index].isEnabled else {
            NSSound.beep()
            return
        }
        let command = commands[matches[index].index]
        var recent = RecentCommands(titles: Self.recentTitles)
        recent.add(command.title)
        UserDefaults.standard.set(recent.titles, forKey: Self.recentKey)
        // Before the field goes away, so it doesn't hand the keyboard to something else.
        giveKeyboardBack()
        dismiss()
        let target = target
        Task { await Self.perform(command.path, for: target) }
    }

    /// Escape, a click outside, or Quick Open taking the palette's place. The keyboard goes back first, so Quick Open
    /// gives it to the editor when it closes, not to the palette's field.
    func close() {
        giveKeyboardBack()
        dismiss()
    }

    private func giveKeyboardBack() {
        guard let target, let window = (target as? NSView)?.window ?? window else { return }
        window.makeFirstResponder(target)
    }

    private func rank() {
        let ranked = CommandSearch.rank(
            commands.map { PaletteCommand(title: $0.title, isEnabled: $0.isEnabled) }, for: query, recent: Self.recentTitles
        )
        matches = ranked
        selection = ranked.isEmpty ? nil : 0
    }

    static var recentTitles: [String] {
        UserDefaults.standard.stringArray(forKey: recentKey) ?? []
    }

    // MARK: Running

    /// Finds the item at `path` again and runs it once SwiftUI has seen the keyboard come back, which turns the focused
    /// commands on again. SwiftUI may have rebuilt the menu items by then.
    private static func perform(_ path: [String], for target: NSResponder?) async {
        for (attempt, delay) in [30, 60, 120, 240].enumerated() {
            try? await Task.sleep(for: .milliseconds(delay))
            guard let menu = NSApp.mainMenu else { break }
            refresh(menu)
            guard let item = items(in: menu, path: []).first(where: { $0.path == path })?.item, isEnabled(item, for: target) else {
                continue
            }
            if item.target == nil, let action = item.action, let receiver = Self.target(for: action, from: target, sender: item) {
                // The menu would start looking from the key window, which may not be the one the palette opened over.
                let handled = NSApp.sendAction(action, to: receiver, from: item)
                record("sent \(action) to \(type(of: receiver)) handled=\(handled) attempt=\(attempt + 1)")
            } else if let owner = item.menu {
                owner.performActionForItem(at: owner.index(of: item))
                record("performed item attempt=\(attempt + 1)")
            }
            return
        }
        record("gave up: not found or disabled")
        NSSound.beep()
    }

    #if DEBUG
    /// How the last command run went, for the test driver.
    static var lastOutcome = ""
    #endif

    private static func record(_ outcome: String) {
        #if DEBUG
        lastOutcome = outcome
        #endif
    }

    // MARK: The menu bar

    /// The view with the keyboard in `window`. A field being edited stands for its field editor.
    private static func keyboardOwner(in window: NSWindow?) -> NSResponder? {
        guard let responder = window?.firstResponder, responder !== window else { return nil }
        if let fieldEditor = responder as? NSTextView, fieldEditor.isFieldEditor {
            return fieldEditor.delegate as? NSResponder
        }
        return responder
    }

    /// Updates every item, as AppKit does right before it shows a menu. That's when SwiftUI fills its items in.
    private static func refresh(_ menu: NSMenu) {
        menu.delegate?.menuNeedsUpdate?(menu)
        menu.update()
        for case let submenu? in menu.items.map(\.submenu) {
            refresh(submenu)
        }
    }

    /// The items that run something, with their paths. Separators, the Services menu, the window list and the app
    /// menu's Quit and Hide items are left out, since they aren't commands for a note.
    private static func items(in menu: NSMenu, path: [String]) -> [(item: NSMenuItem, path: [String])] {
        menu.items.flatMap { item -> [(item: NSMenuItem, path: [String])] in
            let title = item.title.trimmingCharacters(in: .whitespaces)
            guard !item.isHidden, !item.isSeparatorItem, item.view == nil, !title.isEmpty else { return [] }
            let here = path + [title]
            if let submenu = item.submenu {
                return submenu === NSApp.servicesMenu ? [] : items(in: submenu, path: here)
            }
            guard let action = item.action, !leftOut.contains(action), title != menuTitle else { return [] }
            return [(item, here)]
        }
    }

    private static let leftOut: Set<Selector> = [
        #selector(NSApplication.terminate(_:)), #selector(NSApplication.hide(_:)),
        #selector(NSApplication.hideOtherApplications(_:)), #selector(NSApplication.unhideAllApplications(_:)),
        #selector(NSWindow.makeKeyAndOrderFront(_:)),
    ]

    /// Whether `item` would be enabled while `responder` has the keyboard. An item with its own target, like SwiftUI's,
    /// already knows. An item that goes down the responder chain asks whatever takes its action there.
    private static func isEnabled(_ item: NSMenuItem, for responder: NSResponder?) -> Bool {
        guard let action = item.action else { return false }
        guard item.target == nil else { return item.isEnabled }
        guard let receiver = target(for: action, from: responder, sender: item) else { return false }
        if let validator = receiver as? NSMenuItemValidation {
            return validator.validateMenuItem(item)
        }
        if let validator = receiver as? NSUserInterfaceValidations {
            return validator.validateUserInterfaceItem(item)
        }
        return true
    }

    /// What `action` reaches from `responder`, in the order AppKit tries: the responder chain up to the window, then
    /// the window's delegate, the app and the app's delegate.
    private static func target(for action: Selector, from responder: NSResponder?, sender: Any?) -> AnyObject? {
        var window = (responder as? NSView)?.window ?? (responder as? NSWindow)
        var current = responder
        while let next = current {
            if next.responds(to: action) { return next }
            if let supplemental = next.supplementalTarget(forAction: action, sender: sender) { return supplemental as AnyObject }
            if let found = next as? NSWindow { window = found }
            current = next.nextResponder
        }
        let others: [AnyObject?] = [window?.delegate, NSApp, NSApp.delegate]
        return others.compactMap { $0 }.first { $0.responds(to: action) }
    }

    /// The item's shortcut as menus write it, as `⇧⌘K`. An uppercase key means Shift.
    static func shortcut(of item: NSMenuItem) -> String {
        let key = item.keyEquivalent
        guard !key.isEmpty else { return "" }
        var mask = item.keyEquivalentModifierMask
        if key != key.lowercased() { mask.insert(.shift) }
        let modifiers = [(NSEvent.ModifierFlags.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
            .filter { mask.contains($0.0) }.map(\.1).joined()
        let scalar = Int(key.unicodeScalars.first?.value ?? 0)
        let name: String = switch scalar {
        case NSUpArrowFunctionKey: "↑"
        case NSDownArrowFunctionKey: "↓"
        case NSLeftArrowFunctionKey: "←"
        case NSRightArrowFunctionKey: "→"
        case NSHomeFunctionKey: "↖"
        case NSEndFunctionKey: "↘"
        case NSPageUpFunctionKey: "⇞"
        case NSPageDownFunctionKey: "⇟"
        case NSDeleteFunctionKey: "⌦"
        case NSF1FunctionKey...NSF35FunctionKey: "F\(scalar - NSF1FunctionKey + 1)"
        case 0x08, 0x7F: "⌫"
        case 0x09: "⇥"
        case 0x0D, 0x03: "↩"
        case 0x1B: "⎋"
        case 0x20: "Space"
        default: key.uppercased()
        }
        return modifiers + name
    }
}
