#if DEBUG
import AppKit
import VaultKit

extension EditorDriver {
    /// The open note's properties panel, in the editor or in reading view.
    static weak var properties: PropertiesPanelModel?

    /// Steps for the properties panel, which go through the same model methods its controls call. `props` prints
    /// one `drive=prop` line per row: its key, type and what its field holds. `prop=KEY/TEXT` saves `TEXT` in the
    /// property as its field would (`true` or `false` for a checkbox, `YYYY-MM-DD` or `YYYY-MM-DD HH:mm` for dates,
    /// commas between list items). `propitem=KEY/TEXT` adds a list item and `propdrop=KEY/INDEX` removes one.
    /// `propadd=KEY` adds a property the way Add Property and its name field do, `propnew` only opens the name
    /// field and prints the names it suggests, `propremove=KEY` removes a property, `proprename=KEY>NEW` renames
    /// one, `proptype=KEY/TYPE` sets the type in types.json (`text`, `multitext`, `number`, `checkbox`, `date`,
    /// `datetime`), `propfollow=KEY` follows the link a text property holds and `propfocus=KEY` gives the row's
    /// field the keyboard, as the arrow keys do, for the Edit menu's property commands. `menukey=;` prints every menu bar
    /// item that ⌘ and that key reach, in the order AppKit looks for them.
    static func driveProperties(_ command: String, _ argument: String) -> Bool {
        if command == "menukey" {
            printMenuItems(withKey: argument)
            return true
        }
        guard let model = properties else {
            print("drive=error no properties panel")
            return false
        }
        let parts = argument.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        let key = parts[0]
        switch command {
        case "props":
            let header = (textView?.header).map { "header \($0.isHidden ? "hidden" : "shown")" } ?? "no header"
            print("drive=props visible=\(model.isVisible) \(header) display=\(model.settings.display.rawValue) problem=\(model.properties.problem ?? "none") json=\(model.properties.isJSON) focused=\(model.focusedKey ?? "none")")
            for property in model.properties.properties {
                print("drive=prop \(property.key) \(model.type(of: property).obsidianName) \(model.field(for: property))")
            }
            if let problem = model.problem {
                print("drive=prop-problem \(problem)")
            }
        case "prop":
            guard let property = model.properties[key] else { return missing(key) }
            set(property, to: parts.count > 1 ? parts[1] : "", in: model)
        case "propitem":
            guard model.properties[key] != nil else { return missing(key) }
            model.addItem(parts.count > 1 ? parts[1] : "", to: key)
        case "propdrop":
            guard model.properties[key] != nil, let index = Int(parts.count > 1 ? parts[1] : "") else { return missing(argument) }
            model.removeItem(at: index, from: key)
        case "propadd":
            model.addProperty()
            model.newProperty = key
            model.commitNewProperty()
        case "propnew":
            model.addProperty()
            print("drive=propnames \(model.nameSuggestions.joined(separator: ", "))")
        case "propremove":
            model.remove(key)
        case "proprename":
            let names = argument.split(separator: ">", maxSplits: 1).map(String.init)
            guard names.count == 2 else { return missing(argument) }
            model.rename(names[0], to: names[1])
        case "proptype":
            guard let type = PropertyType.choices.first(where: { $0.obsidianName == (parts.count > 1 ? parts[1] : "") }) else {
                return missing(argument)
            }
            model.setType(type, of: key)
        case "propfocus":
            guard model.properties[key] != nil else { return missing(key) }
            model.focusRequest = .row(key)
        case "propfollow":
            guard let text = model.properties[key]?.values.first, let link = PropertyField.link(in: text) else { return missing(key) }
            model.follow(link)
        default:
            return false
        }
        if let problem = model.problem {
            print("drive=prop-problem \(problem)")
        }
        return true
    }

    /// Ends the event the steps run in, the way the app does after a click or a key press. AppKit closes an undo
    /// group at the end of each event, so without this every step lands in one group.
    static func endEvent() async {
        guard let event = NSEvent.otherEvent(
            with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
            subtype: 0, data1: 0, data2: 0
        ) else { return }
        NSApp.postEvent(event, atStart: false)
        let undoManager = textView?.window != nil ? textView?.undoManager : NSApp.windows.first(where: \.isVisible)?.undoManager
        for _ in 0..<50 where (undoManager?.groupingLevel ?? 0) > 0 {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    private static func set(_ property: FrontmatterProperty, to text: String, in model: PropertiesPanelModel) {
        let type = model.type(of: property)
        switch model.field(for: property) {
        case .checkbox:
            model.set(property.key, to: .bool(text == "true"))
        case .date, .dateTime:
            if case .date(let date)? = try? type.value(from: text) {
                model.set(property.key, to: type.value(for: date))
            } else {
                model.set(property.key, to: .null)
            }
        case .list, .tags:
            let items = text.split(separator: ",").map { BaseValue.string($0.trimmingCharacters(in: .whitespaces)) }
            model.set(property.key, to: items.isEmpty ? .null : .list(items))
        default:
            model.set(property.key, text: text, as: type)
        }
    }

    private static func missing(_ what: String) -> Bool {
        print("drive=error no property: \(what)")
        return false
    }

    private static func printMenuItems(withKey key: String) {
        refreshMenuBar()
        func visit(_ menu: NSMenu, path: [String]) {
            for item in menu.items {
                let here = path + [item.title]
                if item.keyEquivalent == key, item.keyEquivalentModifierMask.intersection([.command, .option, .control, .shift]) == .command {
                    print("drive=menukey \(here.joined(separator: " › ")) enabled=\(item.isEnabled)")
                }
                if let submenu = item.submenu {
                    visit(submenu, path: here)
                }
            }
        }
        if let menu = NSApp.mainMenu {
            visit(menu, path: [])
        }
    }
}
#endif
