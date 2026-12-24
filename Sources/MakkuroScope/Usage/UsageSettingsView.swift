// SPDX-License-Identifier: AGPL-3.0-only

import SwiftUI
import Hikaridama

struct UsageSettingsView: View {
    let model: UsageModel
    let compact: Bool
    let sharing: InterfaceSharingModel
    @State private var confirmingEnable = false
    @State private var preview: UsageSummary?
    @State private var showFields = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                CompatibilitySharingView(model: sharing, compact: compact)
                Divider()
                Label(tr("Usage statistics"), systemImage: "chart.bar.xaxis")
                    .font(compact ? .headline : .title2.bold())
                Toggle(tr("Share daily usage statistics"), isOn: Binding(
                    get: { model.enabled },
                    set: { if $0 { confirmingEnable = true } else { model.setEnabled(false) } }
                ))
                .toggleStyle(.switch)
                .disabled(model.storageIssue != nil && !model.enabled)

                Text(tr("Usage summaries contribute to the last 7 and 30 days. Compatibility sharing, diagnostics and Flight Recorder have separate controls."))
                    .font(.callout).foregroundStyle(.secondary)
                Text(tr("Public statistics include groups with just one contributing installation."))
                    .font(.callout).foregroundStyle(.secondary)
                if model.hasLegacyData && !model.enabled {
                    Text(tr("Previous monthly data stays on this Mac. Daily sharing requires new consent."))
                        .font(.caption).foregroundStyle(.secondary)
                    Button(tr("Clear previous monthly data"), role: .destructive) { model.setEnabled(false) }
                }
                Label(translated(model.status), systemImage: model.enabled ? "chart.bar" : "pause.circle")
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
                if model.enabled {
                    LabeledContent(tr("Running version"), value: ReleaseCheck.installedVersion ?? tr("Unavailable"))
                        .font(.callout)
                    LabeledContent(tr("Last version confirmed by server"), value: model.confirmedAppVersion ?? tr("Awaiting confirmation"))
                        .font(.callout)
                }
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
                        Text(tr("Each submission has a random request ID. Separate weekly and monthly IDs rotate on Mondays and the first of each month. The app and website use a random installation ID for rolling 7-day and 30-day totals."))
                        ForEach(UsageMetric.allCases) { metric in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(translated(metric.title) + " · " + metric.unit).fontWeight(.medium)
                                Text(metric.bucketLabels.joined(separator: " / "))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Text(tr("Live measurements are sampled at most once per minute. Charging power requires an active charge state. Each active link and selected PD contract is one observation. Each new, verified test contributes its read and write throughput. Statistics never start a test or read test history."))
                        Text(tr("Each metric uses seven counters. Zeroes count. Missing or invalid readings are skipped. When the app version changes, only the installation ID and running version are needed to update its version group."))
                        Text(tr("Summaries exclude serial numbers, hardware UUIDs, paths, network identifiers, logs and free text."))
                    }
                    .font(.caption).padding(.top, 8)
                }

                VStack(alignment: .leading, spacing: 10) {
                    Text(tr("Local summary previews")).font(.headline)
                    if model.previews.isEmpty && (!model.enabled || !model.currentDayClosed) {
                        Text(model.enabled ? tr("A new live observation starts a daily summary.") : tr("Enable statistics to begin collecting new observations."))
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    ForEach(model.previews) { summary in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(summary.day + " · UTC").font(.headline)
                                Text(summary.id == model.currentSummary?.id ? tr("Collecting locally") : tr("Frozen for sending or retry"))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 4)
                            Button(tr("Preview")) { preview = summary }
                        }
                        .padding(12)
                        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
                    }
                    if model.pendingCount > 0 {
                        Button(tr("Retry pending summaries")) { model.retryPending() }
                            .disabled(!model.canRetry)
                    }
                }
                Text(tr("The first summary is sent immediately. New samples follow after the UTC day ends. Retries last up to 35 days. Turning sharing off clears the installation ID and pending data. Accepted counts remain public."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(compact ? 14 : 20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .confirmationDialog(tr("Enable daily usage statistics?"), isPresented: $confirmingEnable, titleVisibility: .visible) {
            Button(tr("Enable usage statistics")) { model.setEnabled(true) }
            Button(tr("Cancel"), role: .cancel) {}
        } message: {
            Text(tr("The first summary goes out immediately, followed by daily updates. A random installation ID counts this installation once in the last 7 and 30 days. Summaries include counts, model and versions when available.")
                + "\n\n" + tr("Public statistics include groups with just one contributing installation.")
                + "\n\n" + tr("Cloudflare keeps request logs that may include your IP address. Accepted aggregate counts cannot be withdrawn."))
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

    private func identifier(_ label: String, _ id: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).foregroundStyle(.secondary)
            Text(id).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
        }
    }

    private var isCurrent: Bool { model.currentSummary?.requestID == summary.requestID }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(tr("Summary · ") + summary.day).font(.headline)
                Spacer()
                Button(tr("Done")) { dismiss() }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(tr("This preview shows all fields in this submission."))
                        .font(.callout).foregroundStyle(.secondary)
                    LabeledContent(tr("Schema"), value: String(summary.schema))
                    LabeledContent(tr("UTC day"), value: summary.day)
                    LabeledContent(tr("Mac model"), value: summary.model ?? tr("Omitted · unavailable"))
                    LabeledContent("macOS", value: summary.osVersion ?? tr("Omitted · unavailable"))
                    LabeledContent("MakkuroScope", value: summary.appVersion ?? tr("Omitted · unavailable"))
                    identifier(tr("Daily request ID"), summary.requestID)
                    identifier(tr("Weekly ID"), summary.weekID)
                    identifier(tr("Monthly ID"), summary.monthID)
                    if let id = summary.installationID {
                        identifier(tr("Usage installation ID"), id)
                        LabeledContent(tr("First snapshot"), value: summary.initial == true ? tr("Yes") : tr("No"))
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
                        Text(tr("Sending this preview ends collection for the day. Collection resumes at 00:00 UTC."))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if isCurrent {
                Button(tr("Send this daily summary")) {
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
