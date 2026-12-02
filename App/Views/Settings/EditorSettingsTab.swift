import SwiftUI
import VaultKit

/// Obsidian's Editor settings, one control per `app.json` key, under Obsidian's names.
struct EditorSettingsTab: View {
    let settings: SettingBindings

    var body: some View {
        Form {
            Section("Opening Notes") {
                Picker(selection: settings[\.defaultViewMode]) {
                    Text("Editing View").tag(AppSettings.ViewMode.source)
                    Text("Reading View").tag(AppSettings.ViewMode.preview)
                } label: {
                    Text("Default view for new tabs")
                    Text("How a note shows when it opens after a base, a canvas or another file, or in a vault just opened.")
                }
                Picker(selection: settings[\.livePreview]) {
                    Text("Live Preview").tag(true)
                    Text("Source Mode").tag(false)
                } label: {
                    Text("Default editing mode")
                    Text("Source mode shows the note's Markdown as written, like View › Show Markdown Source.")
                }
            }

            Section("Display") {
                Toggle(isOn: settings[\.readableLineLength]) {
                    Text("Readable line length")
                    Text("Keep lines short enough to read. Off, text fills the window's width.")
                }
                Toggle(isOn: settings[\.strictLineBreaks]) {
                    Text("Strict line breaks")
                    Text("In reading view, a single line break joins the lines, as Markdown does. Off, each line shows on its own.")
                }
                Picker(selection: settings[\.propertiesInDocument]) {
                    Text("Visible").tag(AppSettings.PropertiesInDocument.visible)
                    Text("Hidden").tag(AppSettings.PropertiesInDocument.hidden)
                    Text("Source").tag(AppSettings.PropertiesInDocument.source)
                } label: {
                    Text("Properties in document")
                    Text("Source shows them as YAML at the top of the note.")
                }
                Toggle(isOn: settings[\.foldHeading]) {
                    Text("Fold heading")
                    Text("Fold a heading's section with the chevron beside it, in the editor and reading view.")
                }
                Toggle(isOn: settings[\.foldIndent]) {
                    Text("Fold indent")
                    Text("Fold the items nested under a list item.")
                }
                Toggle(isOn: settings[\.showLineNumber]) {
                    Text("Line numbers")
                    Text("Show each line's number left of the text in the visual editor.")
                }
                Toggle(isOn: settings[\.showIndentGuide]) {
                    Text("Indentation guides")
                    Text("Draw a line beside the items nested under a bullet in the visual editor.")
                }
            }

            Section("Behavior") {
                Toggle(isOn: settings[\.spellcheck]) {
                    Text("Spellcheck")
                    Text("Underline misspelled words while you type, in both editors.")
                }
                Toggle(isOn: settings[\.autoPairBrackets]) {
                    Text("Auto pair brackets")
                    Text("Selecting text and typing [[ makes it a link.")
                }
                Toggle(isOn: settings[\.autoPairMarkdown]) {
                    Text("Auto pair Markdown syntax")
                    Text("Typing *, _ or ` types its closer too. With text selected, typing ** makes it bold.")
                }
                Toggle(isOn: settings[\.autoConvertHtml]) {
                    Text("Convert pasted HTML to Markdown")
                    Text("Paste text copied from a web page as Markdown. Edit › Paste and Match Style (⇧⌘V) pastes it without converting.")
                }
            }
        }
        .formStyle(.grouped)
    }
}
