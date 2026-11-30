import SwiftUI
import VaultKit

/// The note's frontmatter as Obsidian shows it: one row per property. Clicking it opens the YAML for editing.
struct PropertiesHeader: View {
    let properties: [FrontmatterProperty]
    let onEdit: () -> Void

    var body: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 16, verticalSpacing: 6) {
            ForEach(Array(properties.enumerated()), id: \.offset) { _, property in
                GridRow {
                    Label(property.key, systemImage: Self.symbol(for: property.key))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .gridColumnAlignment(.leading)
                    PropertyValues(key: property.key, values: property.values)
                }
            }
        }
        .font(.system(size: 13))
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
        .onTapGesture(perform: onEdit)
        .help("Click to edit the properties as YAML")
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Properties")
        .accessibilityAddTraits(.isButton)
    }

    static func symbol(for key: String) -> String {
        switch key.lowercased() {
        case "tags", "tag": "tag"
        case "aliases", "alias": "arrow.turn.up.right"
        case "date", "created", "updated", "modified", "due": "calendar"
        case "status": "circle.dashed"
        default: "text.alignleft"
        }
    }
}

private struct PropertyValues: View {
    let key: String
    let values: [String]

    var body: some View {
        if values.isEmpty {
            Text("Empty").foregroundStyle(.tertiary)
        } else if ["tags", "tag"].contains(key.lowercased()) {
            HStack(spacing: 4) {
                ForEach(values, id: \.self) { tag in
                    Text("#" + tag)
                        .foregroundStyle(.purple)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(.purple.opacity(0.12), in: .capsule)
                }
            }
        } else {
            Text(values.joined(separator: ", "))
        }
    }
}
