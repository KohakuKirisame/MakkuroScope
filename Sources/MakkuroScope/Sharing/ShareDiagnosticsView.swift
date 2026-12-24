// SPDX-License-Identifier: AGPL-3.0-only

import AppKit
import SwiftUI
import ScopeCore
import Hikaridama
import Homura
import GriefSeed

struct ShareDiagnosticsView: View {
    @Bindable var center: FlightCenter
    let compact: Bool
    let sharing: InterfaceSharingModel
    @State private var manager = DiagnoseManager.shared
    @State private var section = "Prepare"
    @State private var source = "Live finding"
    @State private var findingID: UUID?
    @State private var sessionID: UUID?
    @State private var from = Date.now.addingTimeInterval(-3600)
    @State private var through = Date.now
    @State private var recorded: RecordingSlice?
    @State private var preparing = false
    @State private var selectionError: String?
    @State private var deleteID: String?
    @State private var linkHours = 24
    @State private var generation = 0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                if section == "Prepare" && manager.draft == nil {
                    CompatibilitySharingView(model: sharing, compact: compact)
                    Divider()
                }
                Picker(tr("Diagnostic sharing"), selection: $section) {
                    Text(tr("Prepare")).tag("Prepare")
                    Text(tr("My reports ({0})", manager.reports.count)).tag("Reports")
                }.pickerStyle(.segmented).labelsHidden()
                if let error = selectionError ?? manager.error {
                    Label(translated(error), systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.orange)
                }
                if let message = manager.message {
                    Text(translated(message)).font(.callout).foregroundStyle(.secondary)
                }
                if manager.busy {
                    HStack {
                        ProgressView().controlSize(.small)
                        Text(tr("Request in progress…")).font(.callout)
                        Spacer()
                        Button(tr("Cancel")) { manager.cancel() }
                    }
                }
                if section == "Prepare" {
                    if let report = manager.draft { preview(report) } else { selection }
                } else { reports }
            }
            .padding(compact ? 14 : 20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .task { await center.reload() }
        .onDisappear { manager.setAuthorization(false) }
        .onChange(of: source) { _, _ in resetSelection() }
        .onChange(of: sessionID) { _, id in
            resetSelection()
            if let session = center.sessions.first(where: { $0.id == id }) {
                from = session.startedAt
                through = session.endedAt ?? session.lastSampleAt ?? .now
            }
        }
        .onChange(of: from) { _, _ in resetSelection() }
        .onChange(of: through) { _, _ in resetSelection() }
        .confirmationDialog(tr("Delete this report and its share link?"), isPresented: Binding(
            get: { deleteID != nil }, set: { if !$0 { deleteID = nil } }
        ), titleVisibility: .visible, presenting: deleteID) { id in
            Button(tr("Delete report"), role: .destructive) {
                manager.deleteReport(id)
                deleteID = nil
            }
            Button(tr("Cancel"), role: .cancel) { deleteID = nil }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 7) {
            Label(tr("Share diagnostics"), systemImage: "square.and.arrow.up").font(.title2.bold())
            Text(tr("Preview a finding or recording interval before sending it to the developer. Share links show only a redacted summary."))
                .font(.callout).foregroundStyle(.secondary)
            if let host = manager.serviceHost {
                Text(tr("{0} · EU database · 90-day retention", host)).font(.caption).foregroundStyle(.secondary)
            } else {
                Text(tr("The community service endpoint is not configured in this build. You can prepare a local preview."))
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private var selection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker(tr("Source"), selection: $source) {
                Text(tr("Live finding")).tag("Live finding")
                Text(tr("Recorded finding")).tag("Recorded finding")
                Text(tr("Session interval")).tag("Session interval")
            }
            if source == "Live finding" {
                findingPicker(center.findings)
                if center.findings.isEmpty {
                    Text(tr("Live findings appear here when an issue is detected. Saved findings are available under Recorded finding."))
                        .font(.callout).foregroundStyle(.secondary)
                }
            } else {
                Picker(tr("Recording"), selection: $sessionID) {
                    Text(tr("Choose a recording")).tag(nil as UUID?)
                    ForEach(center.sessions) { session in Text(session.name).tag(Optional(session.id)) }
                }
                if sessionID != nil {
                    HStack { Text(tr("From")); Spacer(); RecordingDatePicker(value: $from).fixedSize() }
                    HStack { Text(tr("Through")); Spacer(); RecordingDatePicker(value: $through).fixedSize() }
                    if source == "Recorded finding" {
                        Button(tr("Load findings in interval")) { loadFindings() }.disabled(preparing)
                        if let recorded {
                            findingPicker(recorded.diagnoses)
                            if recorded.diagnoses.isEmpty { Text(tr("No findings in this interval.")).foregroundStyle(.secondary) }
                        }
                    }
                }
                if center.sessions.isEmpty { Text(tr("Start a recording in History to create a saved session.")).foregroundStyle(.secondary) }
            }
            Button(action: prepare) {
                Label(preparing ? tr("Preparing…") : tr("Preview report"), systemImage: "doc.text.magnifyingglass")
            }
            .buttonStyle(.borderedProminent)
            .disabled(preparing || manager.busy || (source == "Session interval" ? sessionID == nil : findingID == nil))
            Text(tr("Preview stays on this Mac. Diagnostic sharing and usage statistics have separate consent."))
                .font(.caption).foregroundStyle(.secondary)
        }.disabled(manager.busy)
    }

    private func findingPicker(_ findings: [Diagnosis]) -> some View {
        Picker(tr("Finding"), selection: $findingID) {
            Text(tr("Choose a finding")).tag(nil as UUID?)
            ForEach(findings) { finding in
                Text(localDate(finding.time, date: .abbreviated, time: .shortened) + " · " + translated(finding.title))
                    .tag(Optional(finding.id))
            }
        }
    }

    private func preview(_ report: DiagnoseReport) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(tr("Exact report preview")).font(.headline)
                Spacer()
                Text(tr("{0} / 32,768 bytes", manager.byteCount)).font(.caption).monospacedDigit()
            }
            Text(report.environmentSource == .recorded ? tr("Environment recorded with this session") : tr("Environment at sharing time"))
                .font(.callout.bold())
            Text([report.model, report.chip, "macOS " + report.osVersion, report.build].compactMap { $0 }.joined(separator: " · "))
                .font(.callout)
            Text(tr("{0} samples · {1} ports · {2} device models · {3} findings", report.sampleCount, report.ports.count, report.devices.count, report.diagnoses.reduce(0) { $0 + $1.count }))
                .font(.callout).foregroundStyle(.secondary)
            Text(tr("Only the fields below are sent. Port and device numbers belong to this report. Fault counts show the latest reported counters. Metric summaries use available samples. PD contract limits and measured power remain separate."))
                .font(.caption).foregroundStyle(.secondary)
            if report.source == .diagnosis, report.sampleCount > 0 {
                Text(tr("Hardware context uses observed samples within 60 seconds of the selected finding."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            DisclosureGroup(tr("Privacy and field selection")) {
                Text(tr("Serial numbers, hardware UUIDs, names, routes, user paths, network identifiers, raw logs, free text and absolute observation times are excluded. Unknown values stay absent. Observed compatibility remains unverified until reviewed."))
                    .font(.caption).foregroundStyle(.secondary).padding(.top, 4)
            }
            ScrollView([.vertical, .horizontal]) {
                Text(manager.preview ?? "").font(.system(size: 11, design: .monospaced))
                    .textSelection(.enabled).fixedSize(horizontal: true, vertical: false)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(10)
            }
            .frame(height: compact ? 170 : 230)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: 8))
            Text(tr("Cloudflare keeps request logs that may include your IP address.")).font(.caption).foregroundStyle(.secondary)
            Toggle(tr("Allow verified compatibility findings to contribute to the community database"), isOn: Binding(
                get: { manager.draft?.contribute ?? false },
                set: { value in do { try manager.setContribution(value) } catch { selectionError = error.localizedDescription } }
            ))
            .font(.callout).disabled(manager.busy)
            Toggle(tr("I authorize sending this exact report"), isOn: Binding(
                get: { manager.authorized }, set: { manager.setAuthorization($0) }
            ))
            .font(.callout.bold()).disabled(manager.busy)
            HStack {
                Button(tr("Cancel")) { manager.discard(); selectionError = nil }.disabled(manager.busy)
                Spacer()
                Button(tr("Send report")) { manager.send() }
                    .buttonStyle(.borderedProminent)
                    .disabled(!manager.authorized || manager.busy || !manager.isConfigured)
            }
        }
    }

    private var reports: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(tr("Management credentials stay in this Mac’s Keychain. Report entries preserve management access after an interrupted upload."))
                .font(.caption).foregroundStyle(.secondary)
            Picker(tr("New link lifetime"), selection: $linkHours) {
                Text(tr("1 hour")).tag(1)
                Text(tr("24 hours")).tag(24)
                Text(tr("7 days")).tag(168)
            }
            if manager.reports.isEmpty {
                Text(tr("Your submitted reports will appear here.")).foregroundStyle(.secondary).padding(.vertical, 12)
            }
            ForEach(manager.reports) { report in reportCard(report) }
        }
    }

    private func reportCard(_ report: ManagedDiagnoseReport) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(tr("Report ") + String(report.id.prefix(8))).font(.headline)
            Text(report.id).font(.system(size: 10, design: .monospaced)).textSelection(.enabled)
            Text(localDate(report.createdAt, date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary)
            if report.state == .unconfirmed { Text(tr("Delivery unconfirmed · management credential saved")).font(.callout).foregroundStyle(.orange) }
            if let expiry = report.expiresAt {
                Text(tr("Report expires ") + localDate(expiry, date: .abbreviated, time: .shortened)).font(.caption)
            }
            Text(report.contribute ? tr("Community review allowed") : tr("Private diagnostic report")).font(.caption)
            if let expiry = report.linkExpiresAt {
                Text(tr("Link expires ") + localDate(expiry, date: .abbreviated, time: .shortened)).font(.caption)
            }
            if let url = manager.shareLinks[report.id], report.linkExpiresAt.map({ $0 > .now }) == true {
                Text(url.absoluteString).font(.system(size: 10, design: .monospaced)).textSelection(.enabled)
                Button(tr("Copy share link")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(url.absoluteString, forType: .string)
                }
            }
            if report.state == .deleted {
                Text(tr("Server deletion confirmed. Remove the remaining local credential.")).font(.caption)
                Button(tr("Finish local cleanup")) { manager.clearDeletedEntry(report.id) }
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack { managementButtons(report) }
                    VStack(alignment: .leading, spacing: 8) { managementButtons(report) }
                }
            }
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 10))
        .disabled(manager.busy)
    }

    @ViewBuilder private func managementButtons(_ report: ManagedDiagnoseReport) -> some View {
        Button(tr("Create link")) { manager.createLink(for: report.id, hours: linkHours) }
            .disabled(!manager.isConfigured)
        Button(tr("Revoke link")) { manager.revokeLink(for: report.id) }
            .disabled(!manager.isConfigured)
        Button(tr("Delete"), role: .destructive) { deleteID = report.id }
            .disabled(!manager.isConfigured)
    }

    private func resetSelection() {
        generation += 1
        recorded = nil
        findingID = nil
        selectionError = nil
        preparing = false
    }

    private func loadFindings() {
        guard let sessionID, from <= through else { selectionError = tr("Choose an interval whose end follows its start."); return }
        let revision = generation
        preparing = true
        Task {
            defer { if generation == revision { preparing = false } }
            do {
                let slice = try await center.store().load(sessionID: sessionID, from: from, through: through)
                guard generation == revision else { return }
                recorded = slice
                findingID = nil
            } catch { if generation == revision { selectionError = error.localizedDescription } }
        }
    }

    private func prepare() {
        selectionError = nil
        guard let appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String else {
            selectionError = tr("Open the MakkuroScope app bundle to prepare a versioned report.")
            return
        }
        let revision = generation
        preparing = true
        Task {
            defer { if generation == revision { preparing = false } }
            do {
                let report: DiagnoseReport
                if source == "Live finding", let finding = center.findings.first(where: { $0.id == findingID }) {
                    report = try DiagnoseBuilder.diagnosis(finding, events: center.events, context: .current, appVersion: appVersion,
                        frames: center.latestFrame.map { [$0] } ?? [])
                } else if source == "Recorded finding", let recorded,
                          let finding = recorded.diagnoses.first(where: { $0.id == findingID }) {
                    report = try DiagnoseBuilder.diagnosis(finding, events: recorded.events,
                        context: recorded.session.context ?? .current, appVersion: appVersion,
                        environmentSource: recorded.session.context == nil ? .sharing : .recorded, frames: recorded.frames)
                } else if source == "Session interval", let sessionID, from <= through {
                    let slice = try await center.store().load(sessionID: sessionID, from: from, through: through)
                    report = try DiagnoseBuilder.session(slice, sharingContext: .current, appVersion: appVersion)
                } else { throw DiagnoseError.invalidSelection }
                guard generation == revision else { return }
                try manager.prepare(report)
            } catch { if generation == revision { selectionError = error.localizedDescription } }
        }
    }
}
