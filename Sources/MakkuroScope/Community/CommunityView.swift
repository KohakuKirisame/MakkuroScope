// SPDX-License-Identifier: AGPL-3.0-only

import SwiftUI
import Charts
import Hikaridama

struct CommunityView: View {
    let compact: Bool
    @State private var model = CommunityModel()
    @State private var page: CommunityPage?
    @State private var weekID = ""
    @State private var monthID = ""
    @State private var query = ""
    @State private var category: CommunityCategory?
    @State private var compatibility: CommunityCompatibility?

    private var selectedPage: CommunityPage {
        if let page { return page }
        if let statistics = model.statistics, statistics.weeks.isEmpty, !statistics.months.isEmpty { return .month }
        return .week
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 5) {
                    Label(tr("Community"), systemImage: "person.3.sequence").font(.title2.bold())
                    Text(tr("Hikaridama · published statistics and reviewed compatibility"))
                        .font(.caption).foregroundStyle(.secondary)
                }
                HStack {
                    Button {
                        model.load()
                    } label: {
                        Label(model.statistics == nil && model.catalog == nil ? tr("Load public data") : tr("Refresh public data"),
                              systemImage: "arrow.clockwise")
                    }
                    .disabled(model.endpoint == nil || model.loading)
                    if model.loading {
                        ProgressView().controlSize(.small)
                        Button(tr("Cancel")) { model.cancel() }
                    }
                }
                Text(tr("Loads public data only when requested. This query sends no hardware summary and requires no contribution permission."))
                    .font(.caption).foregroundStyle(.secondary)
                if model.endpoint == nil {
                    Text(tr("The community service is not configured in this build."))
                        .font(.callout).foregroundStyle(.secondary)
                }
                if let loaded = model.loadedAt {
                    Text(tr("Loaded ") + localDate(loaded, date: .abbreviated, time: .shortened))
                        .font(.caption2).foregroundStyle(.secondary)
                }
                if let endpoint = model.endpoint, let link = URL(string: "/diagnostics#interfaces", relativeTo: endpoint) {
                    Link(destination: link.absoluteURL) {
                        Label(tr("View interface changes on the web"), systemImage: "arrow.up.right.square")
                    }
                    .font(.callout)
                }
                Picker(tr("Community data"), selection: Binding<CommunityPage>(get: { selectedPage }, set: { page = $0 })) {
                    Text(tr("Week")).tag(CommunityPage.week)
                    Text(tr("Month")).tag(CommunityPage.month)
                    Text(tr("Compatibility")).tag(CommunityPage.compatibility)
                }
                .pickerStyle(.segmented).labelsHidden()
                switch selectedPage {
                case .week, .month: statistics
                case .compatibility: library
                }
            }
            .padding(compact ? 14 : 20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onDisappear { model.cancel() }
    }

    @ViewBuilder private var statistics: some View {
        if let issue = model.statisticsIssue { Text(translated(issue)).font(.callout).foregroundStyle(.orange) }
        if let statistics = model.statistics {
            if selectedPage == .week {
                distributions(statistics.weeks, selection: $weekID, label: tr("Week starting Monday (UTC)"),
                              empty: tr("No weekly summaries published yet."))
            } else {
                distributions(statistics.months, selection: $monthID, label: tr("UTC month"),
                              empty: tr("No monthly summaries published yet."))
            }
            VStack(alignment: .leading, spacing: 7) {
                Text(tr("Voluntary participation")).font(.headline)
                Text(tr("Only installations that opted in contribute to these statistics. Each counts once per UTC week or calendar month, even with multiple daily summaries. Shared diagnostics are excluded."))
                    .font(.caption).foregroundStyle(.secondary)
                Text(tr("For each model or version field, the first value received per installation counts. Power and speed use each metric’s valid samples. Missing readings are excluded."))
                    .font(.caption).foregroundStyle(.secondary)
                Text(statistics.threshold == 1
                     ? tr("Public statistics include groups with just one contributing installation.")
                     : tr("Groups contributed by fewer than {0} installations are hidden. Visible percentages use each metric's valid total, including hidden groups; displayed bars may sum to less than 100%. A fully hidden metric withholds its valid total.", statistics.threshold))
                    .font(.caption).foregroundStyle(.secondary)
                if let date = statistics.generatedDate {
                    Text(tr("Published ") + localDate(date, date: .abbreviated, time: .shortened))
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
        } else if !model.loading {
            Text(tr("Load public data to view weekly and monthly statistics.")).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func distributions<Period: CommunityStatisticPeriod>(
        _ periods: [Period], selection: Binding<String>, label: String, empty: String
    ) -> some View {
        if let period = periods.first(where: { $0.id == selection.wrappedValue }) ?? periods.first {
            Picker(label, selection: Binding(get: { period.id }, set: { selection.wrappedValue = $0 })) {
                ForEach(periods) { item in Text(item.id).tag(item.id) }
            }
            Text(period.installations == 1 ? tr("1 participating installation")
                 : tr("{0} participating installations", period.installations.formatted())).font(.callout)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .top), count: compact ? 1 : 2),
                      alignment: .leading, spacing: 14) {
                ForEach(period.orderedGroups) { group in
                    CommunityDistribution(group: group)
                }
            }
            .id(period.id)
        } else {
            Text(empty).font(.callout).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var library: some View {
        if let issue = model.catalogIssue { Text(translated(issue)).font(.callout).foregroundStyle(.orange) }
        if let catalog = model.catalog {
            VStack(alignment: .leading, spacing: 7) {
                Text(tr("Reviewed compatibility")).font(.headline)
                Text(tr("{0} reports · {1} Mac models", catalog.coverage.reports.formatted(), catalog.coverage.models.formatted()))
                    .font(.callout)
                Label(tr("Source: contributor reports reviewed by maintainers"), systemImage: "checkmark.seal")
                    .font(.caption).foregroundStyle(.secondary)
                Text(tr("Each result combines at least five reviewed contributions for the same Mac model and major macOS version. A report can cover several protocols or cable types."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            TextField(tr("Search model, macOS version, cable type or protocol"), text: $query)
                .textFieldStyle(.roundedBorder)
            ViewThatFits(in: .horizontal) {
                HStack { categoryPicker; statusPicker }
                VStack(alignment: .leading, spacing: 8) { categoryPicker; statusPicker }
            }
            let results = catalog.filtered(query: query, category: category, status: compatibility)
            Text(tr("{0} matching entries", results.count.formatted())).font(.caption).foregroundStyle(.secondary)
            if results.isEmpty {
                Text(catalog.items.isEmpty ? tr("No reviewed compatibility reports are published yet.") : tr("No entries match these filters."))
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(results) { item in CommunityCompatibilityRow(item: item) }
                }
            }
            if catalog.items.count == 1_000 {
                Text(tr("The service publishes up to 1,000 entries, ordered by report count. Search filters this published set."))
                    .font(.caption).foregroundStyle(.secondary)
            }
        } else if !model.loading {
            Text(tr("Load public data to browse reviewed compatibility.")).foregroundStyle(.secondary)
        }
    }

    private var categoryPicker: some View {
        Picker(tr("Category"), selection: $category) {
            Text(tr("All categories")).tag(nil as CommunityCategory?)
            ForEach(CommunityCategory.allCases.filter { $0 != .device }) { Text(translated($0.title)).tag(Optional($0)) }
        }
    }
    private var statusPicker: some View {
        Picker(tr("Status"), selection: $compatibility) {
            Text(tr("All conclusions")).tag(nil as CommunityCompatibility?)
            ForEach(CommunityCompatibility.allCases) { Text(translated($0.title)).tag(Optional($0)) }
        }
    }
}

private enum CommunityPage: Hashable { case week, month, compatibility }

private struct CommunityDistribution: View {
    let group: CommunityStatisticGroup
    @State private var expanded = false
    private var visible: [CommunityStatisticItem] { expanded ? group.items : Array(group.items.prefix(8)) }
    private var total: String {
        if group.items.isEmpty && group.suppressed { return tr("Valid total withheld") }
        if group.valid == 1 { return group.basis == .samples ? tr("1 valid observation sample") : tr("1 valid installation") }
        return "\(group.valid.formatted()) \(translated(group.basis.label))"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(translated(group.id.title)).font(.headline)
            Text(total)
                .font(.caption).foregroundStyle(.secondary)
            if visible.isEmpty {
                Text(group.suppressed ? tr("All groups are below the publication threshold.") : tr("No valid observations in this period."))
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(minHeight: 75, alignment: .topLeading)
            } else {
                Chart(visible) { item in
                    BarMark(x: .value(tr("Share"), item.percent), y: .value(tr("Group"), item.label))
                        .foregroundStyle(Palette.accent)
                        .accessibilityLabel(item.label)
                        .accessibilityValue(tr("{0} · {1} percent", item.count, item.percent.formatted()))
                }
                .chartXScale(domain: 0...100)
                .chartXAxis {
                    AxisMarks(values: [0, 50, 100]) { value in
                        AxisGridLine()
                        AxisValueLabel { if let number = value.as(Int.self) { Text("\(number)%") } }
                    }
                }
                .frame(height: CGFloat(max(90, visible.count * 27)))
                ForEach(visible) { item in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(item.label).lineLimit(2)
                        Spacer(minLength: 4)
                        Text(item.count.formatted()).monospacedDigit()
                        Text(item.percent.formatted(.number.precision(.fractionLength(0...2))) + "%")
                            .monospacedDigit().foregroundStyle(.secondary)
                    }
                    .font(.caption)
                }
                if group.items.count > 8 {
                    Button(expanded ? tr("Show first 8 groups") : tr("Show all {0} groups", group.items.count)) { expanded.toggle() }
                        .font(.caption)
                }
            }
            if group.suppressed {
                Label(tr("Small groups hidden"), systemImage: "eye.slash")
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
    }
}

private struct CommunityCompatibilityRow: View {
    let item: CommunityCompatibilityItem
    private var symbol: String {
        switch item.status {
        case .compatible: "checkmark.circle"
        case .limited: "exclamationmark.circle"
        case .incompatible: "xmark.circle"
        }
    }
    private var color: Color {
        switch item.status {
        case .compatible: .green
        case .limited: .orange
        case .incompatible: .red
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(translated(item.category.title) + " · " + translated(item.label)).font(.headline).textSelection(.enabled)
            Text((item.model ?? tr("Mac model unavailable")) + " · macOS " + item.osVersion)
                .font(.caption).foregroundStyle(.secondary)
            Label(translated(item.status.title), systemImage: symbol).font(.callout).foregroundStyle(color)
            Text(tr("Maintainer reviewed · {0} supporting report(s)", item.reports.formatted()))
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
    }
}
