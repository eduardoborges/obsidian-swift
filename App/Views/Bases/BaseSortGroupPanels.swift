import SwiftUI
import VaultKit

/// How a direction reads for a column's type, as Obsidian words it: A to Z for text, oldest first for dates.
enum SortLabels {
    static func labels(for type: PropertyType?) -> (ascending: String, descending: String) {
        switch type {
        case .number: ("Smallest first", "Largest first")
        case .date, .dateTime: ("Oldest first", "Newest first")
        case .checkbox: ("Unchecked first", "Checked first")
        default: ("A to Z", "Z to A")
        }
    }
}

/// The properties the view sorts by, the first one deciding first. Drag a row to change that.
struct BaseSortPanel: View {
    let document: BaseDocument

    var body: some View {
        let sort = document.currentView?.sort ?? []
        VStack(alignment: .leading, spacing: 10) {
            Text("Sort").font(.headline)
            if sort.isEmpty {
                Text("Rows follow the notes' names.")
                    .foregroundStyle(.secondary)
            } else {
                List {
                    ForEach(Array(sort.enumerated()), id: \.offset) { position, order in
                        SortRow(document: document, order: order, position: position, count: sort.count)
                    }
                    .onMove { source, destination in
                        guard let from = source.first else { return }
                        document.moveSort(from: from, to: destination > from ? destination - 1 : destination)
                    }
                }
                .listStyle(.plain)
                .frame(height: CGFloat(sort.count) * 34 + 8)
            }
            Menu("Add Sort", systemImage: "plus") {
                ForEach(document.columnChoices.filter { key in !sort.contains { $0.property == key } }, id: \.self) { key in
                    Button(title(of: key)) { document.addSort(key) }
                }
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
        .padding(14)
        .frame(width: 380, alignment: .leading)
    }

    private func title(of key: String) -> String {
        document.base?.title(for: key) ?? key
    }
}

private struct SortRow: View {
    let document: BaseDocument
    let order: BaseFile.View.Order
    let position: Int
    let count: Int

    var body: some View {
        let labels = SortLabels.labels(for: document.propertyType(of: order.property))
        let title = document.base?.title(for: order.property) ?? order.property
        HStack(spacing: 8) {
            Image(systemName: "line.3.horizontal")
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
            Menu(title) {
                ForEach(document.columnChoices, id: \.self) { key in
                    Button(document.base?.title(for: key) ?? key) { document.setSortProperty(key, at: position) }
                }
            }
            .menuStyle(.borderlessButton)
            .frame(maxWidth: 150, alignment: .leading)
            // The label replaces the menu's title, so the property goes in the value for VoiceOver to read.
            .accessibilityLabel("Sort by")
            .accessibilityValue(title)
            Spacer(minLength: 0)
            Picker("Direction", selection: Binding(
                get: { order.ascending },
                set: { document.setSortDirection(ascending: $0, at: position) }
            )) {
                Text(labels.ascending).tag(true)
                Text(labels.descending).tag(false)
            }
            .labelsHidden()
            .fixedSize()
            Button("Remove Sort", systemImage: "xmark") { document.removeSort(at: position) }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help("Stop sorting by this property")
        }
        .contextMenu {
            Button("Move Up") { document.moveSort(from: position, to: position - 1) }.disabled(position == 0)
            Button("Move Down") { document.moveSort(from: position, to: position + 1) }.disabled(position == count - 1)
        }
    }
}

/// The property the view groups by and the order of its groups: sorted either way, or by hand, which shows only
/// the groups checked, in the order dragged.
struct BaseGroupPanel: View {
    let document: BaseDocument
    @State private var newGroup = ""

    private enum Order: Hashable {
        case ascending, descending, manual
    }

    var body: some View {
        let groupBy = document.currentView?.groupBy
        VStack(alignment: .leading, spacing: 10) {
            Text("Group").font(.headline)
            Picker("Group by", selection: Binding(
                get: { groupBy.map { BaseFile.columnKey($0.property) } },
                set: { document.setGroupBy($0, ascending: groupBy?.ascending ?? true) }
            )) {
                Text("None").tag(String?.none)
                Divider()
                ForEach(document.columnChoices, id: \.self) { key in
                    Text(document.base?.title(for: key) ?? key).tag(Optional(key))
                }
            }
            if let groupBy {
                let labels = SortLabels.labels(for: document.propertyType(of: groupBy.property))
                Picker("Order", selection: Binding(
                    get: { document.currentView?.groupOrder != nil ? Order.manual : groupBy.ascending ? .ascending : .descending },
                    set: { order in
                        switch order {
                        case .manual: document.orderGroupsManually()
                        case .ascending, .descending: document.setGroupDirection(ascending: order == .ascending)
                        }
                    }
                )) {
                    Text(labels.ascending).tag(Order.ascending)
                    Text(labels.descending).tag(Order.descending)
                    Text("Manual").tag(Order.manual)
                }
                if let shown = document.currentView?.groupOrder {
                    manualGroups(shown: shown)
                }
            }
        }
        .padding(14)
        .frame(width: 320, alignment: .leading)
    }

    @ViewBuilder
    private func manualGroups(shown: [BaseValue]) -> some View {
        let hidden = document.groupChoices.filter { choice in !shown.contains { $0.sameGroup(as: choice) } }
        List {
            Section("Shown") {
                ForEach(Array(shown.enumerated()), id: \.offset) { position, value in
                    groupToggle(value, isShown: true)
                        .contextMenu {
                            Button("Move Up") { document.moveGroup(from: position, to: position - 1) }.disabled(position == 0)
                            Button("Move Down") { document.moveGroup(from: position, to: position + 1) }.disabled(position == shown.count - 1)
                        }
                }
                .onMove { source, destination in
                    guard let from = source.first else { return }
                    document.moveGroup(from: from, to: destination > from ? destination - 1 : destination)
                }
            }
            if !hidden.isEmpty {
                Section("Hidden") {
                    // The List matches rows by id across sections, so these can't reuse the Shown rows' positions.
                    ForEach(hidden.map { (id: "hidden " + BaseQuery.groupKey($0), value: $0) }, id: \.id) { group in
                        groupToggle(group.value, isShown: false)
                    }
                }
            }
        }
        // Rows are 25 pt tall, and each section header takes about 48 pt with the list's insets.
        .frame(height: min(CGFloat(shown.count + hidden.count) * 25 + (hidden.isEmpty ? 1 : 2) * 48 + 8, 300))
        HStack {
            TextField("New group", text: $newGroup, prompt: Text("New group"))
                .onSubmit(addGroup)
            Button("Add Group", action: addGroup)
                .disabled(newGroup.trimmingCharacters(in: .whitespaces).isEmpty)
        }
    }

    private func groupToggle(_ value: BaseValue, isShown: Bool) -> some View {
        Toggle(isOn: Binding(get: { isShown }, set: { document.setGroup(value, shown: $0) })) {
            if value.isEmpty {
                Text("No value").foregroundStyle(.secondary)
            } else {
                Text(value.text)
            }
        }
        .help(isShown ? "Hide this group" : "Show this group")
    }

    private func addGroup() {
        document.addGroup(named: newGroup)
        newGroup = ""
    }
}
