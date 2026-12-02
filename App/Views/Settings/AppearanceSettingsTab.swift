import SwiftUI
import VaultKit

/// The Obsidian Appearance setting the app applies, the font size, and Show inline title. Obsidian keeps the font
/// size on each device, not in the vault, and this app does the same, for each vault on this Mac. Show inline title
/// is in the vault's `app.json`, where Obsidian lists it under Editor.
struct AppearanceSettingsTab: View {
    let vault: VaultModel

    var body: some View {
        Form {
            Section("Font") {
                LabeledContent {
                    HStack(spacing: 12) {
                        Slider(value: size, in: FontSize.range, step: FontSize.step)
                            .accessibilityLabel("Font size")
                            .accessibilityValue("\(points) points")
                        Text("\(points) pt")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 40, alignment: .trailing)
                    }
                    .frame(width: 220)
                } label: {
                    Text("Font size")
                    Text("The size of the text in the editor and reading view. View › Increase Font Size and Decrease Font Size also change it. Each vault has its own size on this Mac, as Obsidian keeps it on each device.")
                }
            }
            Section("Interface") {
                Toggle(isOn: SettingBindings(vault: vault)[\.showInlineTitle]) {
                    Text("Show inline title")
                    Text("Shows the note's name above its text, where you can rename it. A new note starts there.")
                }
            }
        }
        .formStyle(.grouped)
    }

    private var size: Binding<Double> {
        Binding { vault.fontSize } set: { vault.setFontSize($0) }
    }

    private var points: String {
        vault.fontSize.formatted(.number.precision(.fractionLength(0...1)))
    }
}
