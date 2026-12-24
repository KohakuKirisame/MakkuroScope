// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI
import Sibyl

enum MeaningFilter: CaseIterable {
    case all, unknown, missing, unavailable, labeled

    @MainActor var name: String {
        switch self {
        case .all: tr("All")
        case .unknown: tr("Unknown meaning")
        case .missing: tr("Not found")
        case .unavailable: tr("Unavailable")
        case .labeled: tr("My labels")
        }
    }

    var symbol: String {
        switch self {
        case .all: "list.bullet"
        case .unknown: "questionmark.circle.fill"
        case .missing: "magnifyingglass.circle.fill"
        case .unavailable: "minus.circle"
        case .labeled: "tag.fill"
        }
    }

    @MainActor var color: Color {
        switch self {
        case .all: .primary
        case .unknown: .orange
        case .missing: .purple
        case .unavailable: .secondary
        case .labeled: Palette.accent
        }
    }
}

struct MeaningRow: Identifiable {
    enum ID: Hashable {
        case observed(String)
        case missing(InterfaceProbe)
    }
    let id: ID
    let service: String
    let key: String
    let field: InterfaceField?
    let missing: MissingProperty?
    let schema: FieldSchema?
    let label: FieldMeaning?

    init(field: InterfaceField, node: InterfaceNode, context: InterfaceContext, meanings: [FieldSchema: FieldMeaning]) {
        id = .observed(field.id); service = node.service; key = field.key
        self.field = field; missing = nil
        schema = FieldSchema(context: context, node: node, field: field)
        label = schema.flatMap { meanings[$0] }
    }

    init(missing: MissingProperty) {
        id = .missing(missing.id); service = missing.id.service; key = missing.id.key
        field = nil; self.missing = missing; schema = nil; label = nil
    }

    var status: MeaningFilter? {
        if missing != nil { return .missing }
        if field?.value.kind == .unavailable { return .unavailable }
        if label != nil { return .labeled }
        return field?.needsInterpretation == true ? .unknown : nil
    }

    @MainActor var location: String {
        let prefix = "registry." + service + "."
        if let node = field?.nodeID, node.hasPrefix(prefix) {
            return service + " #" + node.dropFirst(prefix.count)
        }
        return translated(service)
    }

    @MainActor func matches(_ search: String) -> Bool {
        guard !search.isEmpty else { return true }
        let name = field?.meaning ?? missing?.meaning ?? ""
        let source = field?.source ?? ""
        return [key, service, name, translated(name), source, translated(source), label?.displayName ?? ""]
            .contains { $0.localizedCaseInsensitiveContains(search) }
    }
}

struct MeaningBrowser: View {
    @Bindable var model: ExplorerModel
    var showDetail: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(tr("{0} matching fields", model.visibleRows.count)).font(.caption).foregroundStyle(.secondary)
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 3) {
                        ForEach(model.visibleRows) { row in
                            Button { model.selection = row.id; showDetail?() } label: { cell(row) }
                                .buttonStyle(.plain)
                        }
                    }
                }
                .onChange(of: model.selection, initial: true) { _, selected in
                    if let selected { reader.scrollTo(selected) }
                }
            }.frame(height: showDetail == nil ? 340 : 210)
        }
    }

    private func cell(_ row: MeaningRow) -> some View {
        let selected = model.selection == row.id
        return VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .top) {
                Text(row.key).font(.system(.caption, design: .monospaced)).lineLimit(3)
                Spacer(minLength: 4)
                if let field = row.field, model.comparison?.afterID == model.current?.id,
                   model.comparison?.changes.contains(where: { $0.fieldID == field.id && $0.kind == .added }) == true {
                    Text(tr("New")).font(.caption2.bold()).foregroundStyle(.green)
                }
            }
            HStack {
                if let status = row.status {
                    Label(status.name, systemImage: status.symbol).fontWeight(.semibold).foregroundStyle(status.color)
                }
                Text(row.location).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }.font(.caption2)
            if let field = row.field {
                Text(translated(field.value.label) + (field.unit.map { " " + $0 } ?? ""))
                    .font(.caption).lineLimit(2)
                if let label = row.label { Text(label.displayName).font(.caption).foregroundStyle(Palette.accent) }
            } else if let missing = row.missing {
                Text(translated(missing.meaning)).font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(7)
        .background(selected ? Palette.selected : (row.status?.color ?? .clear).opacity(0.07), in: RoundedRectangle(cornerRadius: 6))
        .overlay { if selected { RoundedRectangle(cornerRadius: 6).stroke(Palette.accent) } }
    }
}

struct MeaningFilters: View {
    @Bindable var model: ExplorerModel

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) { buttons }
            LazyVGrid(columns: [.init(.adaptive(minimum: 146), alignment: .leading)]) { buttons }
        }
    }

    private var buttons: some View {
        ForEach(MeaningFilter.allCases, id: \.self) { filter in
            let active = model.filter == filter
            Button { model.filter = filter } label: {
                HStack(spacing: 4) {
                    Image(systemName: filter.symbol).foregroundStyle(filter.color)
                    Text(filter.name)
                    Text(String(model.counts[filter, default: 0])).monospacedDigit().bold()
                }.font(.caption).padding(.horizontal, 8).padding(.vertical, 5)
                    .background(filter.color.opacity(active ? 0.13 : 0.05), in: Capsule())
                    .overlay { if active { Capsule().stroke(filter.color) } }
            }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
        }
    }
}
