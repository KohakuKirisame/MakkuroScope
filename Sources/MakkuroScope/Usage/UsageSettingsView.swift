// SPDX-License-Identifier: AGPL-3.0-only

import SwiftUI
import Hikaridama

struct UsageSettingsView: View {
    let model: UsageModel
    let compact: Bool
    @State private var confirmingEnable = false
    @State private var preview: UsageSummary?
    @State private var showFields = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 5) {
                    Label(tr("Usage statistics"), systemImage: "chart.bar.xaxis").font(.title2.bold())
                    Text(tr("Hikaridama · voluntary monthly participation"))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Toggle(tr("Contribute monthly usage statistics"), isOn: Binding(
                    get: { model.enabled },
                    set: { if $0 { confirmingEnable = true } else { model.setEnabled(false) } }
                ))
                .toggleStyle(.switch)
                .disabled(model.storageIssue != nil && !model.enabled)

                Text(tr("One summary per active installation per UTC calendar month. This permission is separate from diagnostic sharing and Flight Recorder."))
                    .font(.callout).foregroundStyle(.secondary)
                Label(translated(model.status), systemImage: model.enabled ? "chart.bar" : "pause.circle")
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
                if model.sending { ProgressView().controlSize(.small) }
                if let issue = model.storageIssue {
                    Text(translated(issue)).font(.callout).foregroundStyle(.orange).textSelection(.enabled)
                    if !model.enabled {
                        Button(tr("Clear pending data again")) { model.setEnabled(false) }
                    }
                }
                if let issue = model.issue {
                    Text(translated(issue)).font(.callout).foregroundStyle(.orange).textSelection(.enabled)
                }
                if let endpoint = model.endpoint {
                    LabeledContent(tr("Service"), value: endpoint.host ?? endpoint.absoluteString)
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text(tr("The service is not configured in this build. Enabled statistics stay on this Mac until a service is configured."))
                        .font(.caption).foregroundStyle(.secondary)
                }

                Divider()
                DisclosureGroup(tr("Fields and sampling"), isExpanded: $showFields) {
                    VStack(alignment: .leading, spacing: 9) {
                        Text(tr("UTC month, a fresh random monthly request ID, Mac model, macOS version, MakkuroScope version, and five independent sets of seven histogram counters."))
                        ForEach(UsageMetric.allCases) { metric in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(translated(metric.title) + " · " + metric.unit).fontWeight(.medium)
                                Text(metric.bucketLabels.joined(separator: " / "))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Text(tr("Live measurements are sampled at most once per minute. Charging power requires an active charge state. Each active link and selected PD contract is one observation. Each new, verified test contributes its read and write throughput. Statistics never start a test or read test history."))
                        Text(tr("Missing and invalid readings are excluded. Real zeroes count. Ratings, contracts, measured charging and throughput stay separate. Model and version fields describe the month's first active observation. Unavailable fields are omitted."))
                        Text(tr("The monthly summary excludes serial numbers, hardware UUIDs, paths, network identifiers, raw logs and free text. The service uses a fresh ID each month and stores the aggregate counts in the EU."))
                    }
                    .font(.caption).padding(.top, 8)
                }

                VStack(alignment: .leading, spacing: 10) {
                    Text(tr("Local summary previews")).font(.headline)
                    if model.previews.isEmpty {
                        Text(model.enabled ? tr("A new live observation creates this month's summary.") : tr("Enable statistics to begin collecting new observations."))
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    ForEach(model.previews) { summary in
                        VStack(alignment: .leading, spacing: 7) {
                            HStack {
                                Text(summary.month + " · UTC").font(.headline)
                                Spacer(minLength: 4)
                                Button(tr("Preview")) { preview = summary }
                            }
                            Text(summary.id == model.currentSummary?.id ? tr("Collecting locally") : tr("Frozen for sending or retry"))
                                .font(.caption).foregroundStyle(.secondary)
                            ForEach(UsageMetric.allCases) { metric in
                                LabeledContent(metric.title, value: summary.bins[metric].reduce(0, +).formatted())
                                    .font(.caption)
                            }
                            Text(tr("Counts are valid observations for each metric."))
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                        .padding(12)
                        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
                    }
                    if model.pendingCount > 0 {
                        Button(tr("Retry pending summaries")) { model.retryPending() }
                            .disabled(!model.canRetry)
                    }
                }
                Text(tr("After the UTC month ends, its summary is sealed and sent on the next active run. Offline retries retain the exact summary and request ID for up to 12 past months. Turning this off stops sending and clears every local pending summary. Accepted aggregate counts cannot be withdrawn."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(compact ? 14 : 20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .confirmationDialog(tr("Enable monthly usage statistics?"), isPresented: $confirmingEnable, titleVisibility: .visible) {
            Button(tr("Enable usage statistics")) { model.setEnabled(true) }
            Button(tr("Cancel"), role: .cancel) {}
        } message: {
            Text(tr("Collect only new observations while enabled and send one summary per UTC month. Review the fields and intervals below. You can turn this off at any time to stop sending and clear pending data."))
        }
        .sheet(item: $preview) { summary in
            UsagePreviewSheet(summary: summary, model: model, compact: compact)
        }
    }
}

private struct UsagePreviewSheet: View {
    let summary: UsageSummary
    let model: UsageModel
    let compact: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var showJSON = false

    private var isCurrent: Bool { model.currentSummary?.requestID == summary.requestID }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(tr("Summary · ") + summary.month).font(.headline)
                Spacer()
                Button(tr("Done")) { dismiss() }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(tr("This is the complete payload for this month. No additional device fields are attached."))
                        .font(.callout).foregroundStyle(.secondary)
                    LabeledContent(tr("Schema"), value: String(summary.schema))
                    LabeledContent(tr("Month"), value: summary.month + " UTC")
                    LabeledContent(tr("Mac model"), value: summary.model ?? tr("Omitted · unavailable"))
                    LabeledContent("macOS", value: summary.osVersion ?? tr("Omitted · unavailable"))
                    LabeledContent("MakkuroScope", value: summary.appVersion ?? tr("Omitted · unavailable"))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(tr("Random monthly request ID")).foregroundStyle(.secondary)
                        Text(summary.requestID).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                    }
                    ForEach(UsageMetric.allCases) { metric in
                        VStack(alignment: .leading, spacing: 5) {
                            Text(translated(metric.title) + " · " + metric.unit).font(.headline)
                            ForEach(Array(metric.bucketLabels.enumerated()), id: \.offset) { index, label in
                                LabeledContent(label, value: summary.bins[metric][index].formatted())
                            }
                            Text(tr("Valid samples: {0}", summary.bins[metric].reduce(0, +)))
                                .foregroundStyle(.secondary)
                        }
                        .font(.caption)
                    }
                    DisclosureGroup(tr("Exact JSON"), isExpanded: $showJSON) {
                        if let json = try? summary.json() {
                            Text(json).font(.system(.caption2, design: .monospaced))
                                .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                        } else {
                            Text(tr("This summary is invalid and cannot be sent.")).foregroundStyle(.orange)
                        }
                    }
                    if isCurrent {
                        Text(tr("Sending now freezes exactly this preview and ends this month's contribution. Further observations are excluded until next month."))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if isCurrent {
                Button(tr("Send this month's summary")) {
                    model.submitCurrent(preview: summary)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(!model.enabled || !model.configured || model.sending || model.storageIssue != nil)
            }
        }
        .padding(16)
        .frame(minWidth: compact ? 300 : 500, idealWidth: compact ? 320 : 580,
               minHeight: 340, idealHeight: compact ? 420 : 500, maxHeight: compact ? 440 : 550)
    }
}
