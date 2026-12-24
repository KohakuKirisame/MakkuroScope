// SPDX-License-Identifier: AGPL-3.0-only

import SwiftUI
import Charts
import Hikaridama

struct CommunityView: View {
    let compact: Bool
    @State private var model = CommunityModel()
    @State private var page = CommunityPage.statistics
    @State private var monthID = ""
    @State private var query = ""
    @State private var category: CommunityCategory?
    @State private var compatibility: CommunityCompatibility?

    private var selectedMonth: CommunityStatisticMonth? {
        guard let months = model.statistics?.months else { return nil }
        return months.first { $0.month == monthID } ?? months.first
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
                Picker(tr("Community data"), selection: $page) {
                    Text(tr("Monthly statistics")).tag(CommunityPage.statistics)
                    Text(tr("Compatibility")).tag(CommunityPage.compatibility)
                }
                .pickerStyle(.segmented)
                switch page {
                case .statistics: statistics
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
            VStack(alignment: .leading, spacing: 7) {
                Text(tr("Voluntary participation")).font(.headline)
                Text(tr("These distributions describe installations that opted in and contributed a monthly summary. They do not represent all Macs or all MakkuroScope users. Diagnostic shares are excluded from usage counts."))
                    .font(.caption).foregroundStyle(.secondary)
                Text(tr("Groups contributed by fewer than {0} installations are hidden. Visible percentages use each metric's valid total, including hidden groups; displayed bars may sum to less than 100%. A fully hidden metric withholds its valid total.", statistics.threshold))
                    .font(.caption).foregroundStyle(.secondary)
                if let date = statistics.generatedDate {
                    Text(tr("Published ") + localDate(date, date: .abbreviated, time: .shortened))
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
            if let month = selectedMonth {
                Picker(tr("UTC month"), selection: Binding(
                    get: { selectedMonth?.month ?? "" }, set: { monthID = $0 }
                )) {
                    ForEach(statistics.months) { item in Text(item.month).tag(item.month) }
                }
                Text(tr("{0} participating installation summaries", month.installations.formatted()))
                    .font(.callout)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .top), count: compact ? 1 : 2),
                          alignment: .leading, spacing: 14) {
                    ForEach(month.orderedGroups) { group in
                        CommunityDistribution(group: group)
                    }
                }
                Text(tr("Model and version shares count valid installation summaries. Power and speed distributions count their own valid observations. Missing readings are excluded; charging, negotiated rates, tested throughput, adapter ratings and PD contracts remain separate."))
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text(tr("No published month meets the participation threshold yet."))
                    .font(.callout).foregroundStyle(.secondary)
            }
        } else if !model.loading {
            Text(tr("Load public data to view monthly statistics.")).foregroundStyle(.secondary)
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
                Text(tr("Only explicitly shared, community-approved and reviewed reports appear here. Conclusions apply to the listed Mac model and OS. A report can cover several devices, cables or ports."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            TextField(tr("Search model, OS, USB VID:PID or protocol"), text: $query)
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
            ForEach(CommunityCategory.allCases) { Text(translated($0.title)).tag(Optional($0)) }
        }
    }
    private var statusPicker: some View {
        Picker(tr("Status"), selection: $compatibility) {
            Text(tr("All conclusions")).tag(nil as CommunityCompatibility?)
            ForEach(CommunityCompatibility.allCases) { Text(translated($0.title)).tag(Optional($0)) }
        }
    }
}

private enum CommunityPage: Hashable { case statistics, compatibility }

private struct CommunityDistribution: View {
    let group: CommunityStatisticGroup
    @State private var expanded = false
    private var visible: [CommunityStatisticItem] { expanded ? group.items : Array(group.items.prefix(8)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(translated(group.id.title)).font(.headline)
            Text(group.items.isEmpty && group.suppressed ? tr("Valid total withheld") : "\(group.valid.formatted()) \(translated(group.basis.label))")
                .font(.caption).foregroundStyle(.secondary)
            if visible.isEmpty {
                Text(group.suppressed ? tr("All groups are below the publication threshold.") : tr("No valid observations in this month."))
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
