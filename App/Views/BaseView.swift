import AppKit
import SwiftUI
import VaultKit

/// A base as a Notion-style table: one row per note, one column per property or formula, and the
/// view's summaries in a row under the columns. Read-only for now.
struct BaseView: View {
    let item: VaultItem
    let vault: VaultModel

    @State private var base: BaseFile?
    @State private var query: BaseQuery?
    @State private var table: BaseTable?
    @State private var viewIndex = 0
    @State private var loadError: String?

    var body: some View {
        Group {
            if let loadError {
                ContentUnavailableView("Can't Open This Base", systemImage: "tablecells.badge.ellipsis", description: Text(loadError))
            } else if let base, let table {
                VStack(alignment: .leading, spacing: 0) {
                    BaseHeader(views: base.views.map(\.name), viewIndex: $viewIndex, rowCount: table.rows.count)
                    ForEach(base.problems + table.problems, id: \.self) { problem in
                        Label(problem, systemImage: "exclamationmark.triangle.fill")
                            .font(.callout)
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 20)
                            .padding(.bottom, 6)
                    }
                    Divider()
                    BaseTableView(table: table, vault: vault)
                }
            } else if base?.views.isEmpty == true {
                ContentUnavailableView("No Views", systemImage: "tablecells", description: Text("This base has no views yet."))
            } else {
                ProgressView()
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
        .task(id: item.path) { await load() }
        // Notes may have changed in another app, so the table catches up when this one comes back.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await load() }
        }
        .onChange(of: viewIndex) { updateTable() }
    }

    private func load() async {
        let base: BaseFile
        do {
            base = try BaseFile.parse(try String(contentsOf: item.url, encoding: .utf8))
        } catch let error as BaseError {
            loadError = error.message
            return
        } catch {
            loadError = error.localizedDescription
            return
        }

        // Reading every file in the vault is slow on a big one, so it happens off the main thread.
        let files = vault.tree.allFiles
        let records = await Task.detached { files.map(BaseRecord.load) }.value
        self.base = base
        query = BaseQuery(base: base, basePath: item.path, records: records, resolver: vault.resolver)
        viewIndex = min(viewIndex, max(base.views.count - 1, 0))
        loadError = nil
        updateTable()
    }

    private func updateTable() {
        guard let base, let query, base.views.indices.contains(viewIndex) else {
            table = nil
            return
        }
        table = query.table(for: base.views[viewIndex])
    }
}

private struct BaseHeader: View {
    let views: [String]
    @Binding var viewIndex: Int
    let rowCount: Int

    var body: some View {
        HStack {
            if views.count > 1 {
                Picker("View", selection: $viewIndex) {
                    ForEach(views.indices, id: \.self) { index in
                        Text(views[index]).tag(index)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            } else if let name = views.first {
                Text(name).font(.headline)
            }
            Spacer()
            Text(rowCount == 1 ? "1 result" : "\(rowCount) results")
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
    }
}

private struct BaseTableView: View {
    let table: BaseTable
    let vault: VaultModel
    private let alignments: [String: Alignment]

    init(table: BaseTable, vault: VaultModel) {
        self.table = table
        self.vault = vault
        // Numbers line up on the right, like in a spreadsheet.
        alignments = Dictionary(uniqueKeysWithValues: table.columns.enumerated().map { index, column in
            let values = table.rows.map { $0.cells[index] }.filter { !$0.isEmpty }
            let isNumeric = !values.isEmpty && values.allSatisfy { if case .number = $0 { true } else { false } }
            return (column.key, isNumeric ? Alignment.trailing : .leading)
        })
    }

    var body: some View {
        ScrollView([.horizontal, .vertical]) {
            Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                GridRow {
                    ForEach(table.columns) { column in
                        Text(column.title)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .cell(width: width(of: column), alignment: alignment(of: column))
                    }
                }
                Divider()

                ForEach(table.rows) { row in
                    GridRow {
                        ForEach(Array(table.columns.enumerated()), id: \.element.id) { index, column in
                            BaseCell(value: row.cells[index], row: row, isName: column.key == "file.name", vault: vault)
                                .cell(width: width(of: column), alignment: alignment(of: column))
                        }
                    }
                    Divider()
                }

                if table.summaries.contains(where: { $0 != nil }) {
                    GridRow {
                        ForEach(Array(table.columns.enumerated()), id: \.element.id) { index, column in
                            SummaryCell(summary: table.summaries[index])
                                .cell(width: width(of: column), alignment: alignment(of: column))
                        }
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 20)
        }
    }

    private func width(of column: BaseTable.Column) -> CGFloat {
        column.key == "file.name" ? 180 : 110
    }

    private func alignment(of column: BaseTable.Column) -> Alignment {
        alignments[column.key] ?? .leading
    }
}

private struct BaseCell: View {
    let value: BaseValue
    let row: BaseTable.Row
    let isName: Bool
    let vault: VaultModel

    var body: some View {
        if isName {
            Button {
                vault.reveal(row.item)
            } label: {
                Label(row.item.name, systemImage: row.item.kind == .note ? "doc.text" : "doc")
                    .lineLimit(1)
            }
            .buttonStyle(.plain)
            .help("Open \(row.item.name)")
        } else {
            BaseValueView(value: value, vault: vault)
        }
    }
}

struct BaseValueView: View {
    let value: BaseValue
    let vault: VaultModel

    var body: some View {
        switch value {
        case .null:
            Text("")
        case .bool(let isOn):
            Image(systemName: isOn ? "checkmark.square.fill" : "square")
                .foregroundStyle(isOn ? Color.accentColor : .secondary)
                .accessibilityLabel(isOn ? "Yes" : "No")
        case .number(let number):
            Text(number.formatted(.number.precision(.fractionLength(0...2))))
                .monospacedDigit()
        case .date(let date):
            Text(date.formatted(Self.dateStyle))
        case .list(let items):
            Text(items.map(\.text).joined(separator: ", "))
                .lineLimit(1)
        case .link(let target):
            Button(target) { vault.follow(WikiLink(target: target)) }
                .buttonStyle(.link)
        case .error(let message):
            Label("Error", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
                .help(message)
        default:
            Text(value.text)
                .lineLimit(1)
        }
    }

    /// Dates from properties are calendar dates kept at UTC midnight, so they're shown in UTC too.
    static let dateStyle: Date.FormatStyle = {
        var style = Date.FormatStyle(date: .abbreviated, time: .omitted)
        style.timeZone = .gmt
        return style
    }()
}

private struct SummaryCell: View {
    let summary: BaseTable.Summary?

    var body: some View {
        if let summary {
            // The label sits above the value so a long custom summary name doesn't push the value out.
            VStack(alignment: .trailing, spacing: 1) {
                Text(summary.name)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .truncationMode(.middle)
                Text(Self.text(for: summary.value))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .help("\(summary.name): \(Self.text(for: summary.value))")
        } else {
            Text("")
        }
    }

    private static func text(for value: BaseValue) -> String {
        switch value {
        case .number(let number): number.formatted(.number.precision(.fractionLength(0...2)))
        case .date(let date): date.formatted(BaseValueView.dateStyle)
        default: value.text
        }
    }
}

private extension View {
    func cell(width: CGFloat, alignment: Alignment) -> some View {
        frame(width: width - 16, alignment: alignment)
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
    }
}
