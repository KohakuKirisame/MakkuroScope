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
                Picker("Diagnostic sharing", selection: $section) {
                    Text("Prepare").tag("Prepare")
                    Text("My reports (\(manager.reports.count))").tag("Reports")
                }.pickerStyle(.segmented).labelsHidden()
                if let error = selectionError ?? manager.error {
                    Label(error, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.orange)
                }
                if let message = manager.message {
                    Text(message).font(.callout).foregroundStyle(.secondary)
                }
                if manager.busy {
                    HStack {
                        ProgressView().controlSize(.small)
                        Text("Request in progress…").font(.callout)
                        Spacer()
                        Button("Cancel") { manager.cancel() }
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
        .confirmationDialog("Delete this report and its share link?", isPresented: Binding(
            get: { deleteID != nil }, set: { if !$0 { deleteID = nil } }
        ), titleVisibility: .visible, presenting: deleteID) { id in
            Button("Delete report", role: .destructive) {
                manager.deleteReport(id)
                deleteID = nil
            }
            Button("Cancel", role: .cancel) { deleteID = nil }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 7) {
            Label("Share diagnostics", systemImage: "square.and.arrow.up").font(.title2.bold())
            Text("Choose a finding or recording interval, review its fields, then authorize this report.")
                .font(.callout).foregroundStyle(.secondary)
            if let host = manager.serviceHost {
                Text("\(host) · EU database · 90-day retention").font(.caption).foregroundStyle(.secondary)
            } else {
                Text("The community service endpoint is not configured in this build. You can prepare a local preview.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private var selection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Source", selection: $source) {
                Text("Live finding").tag("Live finding")
                Text("Recorded finding").tag("Recorded finding")
                Text("Session interval").tag("Session interval")
            }
            if source == "Live finding" {
                findingPicker(center.findings)
                if center.findings.isEmpty {
                    Text("Live findings appear here when an issue is detected. Saved findings are available under Recorded finding.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            } else {
                Picker("Recording", selection: $sessionID) {
                    Text("Choose a recording").tag(nil as UUID?)
                    ForEach(center.sessions) { session in Text(session.name).tag(Optional(session.id)) }
                }
                if sessionID != nil {
                    HStack { Text("From"); Spacer(); RecordingDatePicker(value: $from).fixedSize() }
                    HStack { Text("Through"); Spacer(); RecordingDatePicker(value: $through).fixedSize() }
                    if source == "Recorded finding" {
                        Button("Load findings in interval") { loadFindings() }.disabled(preparing)
                        if let recorded {
                            findingPicker(recorded.diagnoses)
                            if recorded.diagnoses.isEmpty { Text("No findings in this interval.").foregroundStyle(.secondary) }
                        }
                    }
                }
                if center.sessions.isEmpty { Text("Start a recording in History to create a saved session.").foregroundStyle(.secondary) }
            }
            Button(action: prepare) {
                Label(preparing ? "Preparing…" : "Preview report", systemImage: "doc.text.magnifyingglass")
            }
            .buttonStyle(.borderedProminent)
            .disabled(preparing || manager.busy || (source == "Session interval" ? sessionID == nil : findingID == nil))
            Text("Preview stays on this Mac. Diagnostic sharing and usage statistics have separate consent.")
                .font(.caption).foregroundStyle(.secondary)
        }.disabled(manager.busy)
    }

    private func findingPicker(_ findings: [Diagnosis]) -> some View {
        Picker("Finding", selection: $findingID) {
            Text("Choose a finding").tag(nil as UUID?)
            ForEach(findings) { finding in
                Text(finding.time.formatted(date: .abbreviated, time: .shortened) + " · " + finding.title)
                    .tag(Optional(finding.id))
            }
        }
    }

    private func preview(_ report: DiagnoseReport) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Exact report preview").font(.headline)
                Spacer()
                Text("\(manager.byteCount) / 32,768 bytes").font(.caption).monospacedDigit()
            }
            Text(report.environmentSource == .recorded ? "Environment recorded with this session" : "Environment at sharing time")
                .font(.callout.bold())
            Text([report.model, report.chip, "macOS " + report.osVersion, report.build].compactMap { $0 }.joined(separator: " · "))
                .font(.callout)
            Text("\(report.sampleCount) samples · \(report.ports.count) ports · \(report.devices.count) device models · \(report.diagnoses.reduce(0) { $0 + $1.count }) findings")
                .font(.callout).foregroundStyle(.secondary)
            Text("Only the fields below are sent. Port and device numbers belong to this report. Fault counts show the latest reported counters. Metric summaries use available samples. PD contract limits and measured power remain separate.")
                .font(.caption).foregroundStyle(.secondary)
            if report.source == .diagnosis, report.sampleCount > 0 {
                Text("Hardware context uses observed samples within 60 seconds of the selected finding.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            DisclosureGroup("Privacy and field selection") {
                Text("Serial numbers, hardware UUIDs, names, routes, user paths, network identifiers, raw logs, free text and absolute observation times are excluded. Unknown values stay absent. Observed compatibility remains unverified until reviewed.")
                    .font(.caption).foregroundStyle(.secondary).padding(.top, 4)
            }
            ScrollView([.vertical, .horizontal]) {
                Text(manager.preview ?? "").font(.system(size: 11, design: .monospaced))
                    .textSelection(.enabled).fixedSize(horizontal: true, vertical: false)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(10)
            }
            .frame(height: compact ? 170 : 230)
            .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 8))
            Toggle("Allow verified compatibility findings to contribute to the community database", isOn: Binding(
                get: { manager.draft?.contribute ?? false },
                set: { value in do { try manager.setContribution(value) } catch { selectionError = error.localizedDescription } }
            ))
            .font(.callout).disabled(manager.busy)
            Toggle("I authorize sending this exact report", isOn: Binding(
                get: { manager.authorized }, set: { manager.setAuthorization($0) }
            ))
            .font(.callout.bold()).disabled(manager.busy)
            HStack {
                Button("Cancel") { manager.discard(); selectionError = nil }.disabled(manager.busy)
                Spacer()
                Button("Send report") { manager.send() }
                    .buttonStyle(.borderedProminent)
                    .disabled(!manager.authorized || manager.busy || !manager.isConfigured)
            }
        }
    }

    private var reports: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Management credentials stay in this Mac’s Keychain. Report entries preserve management access after an interrupted upload.")
                .font(.caption).foregroundStyle(.secondary)
            Picker("New link lifetime", selection: $linkHours) {
                Text("1 hour").tag(1)
                Text("24 hours").tag(24)
                Text("7 days").tag(168)
            }
            if manager.reports.isEmpty {
                Text("Your submitted reports will appear here.").foregroundStyle(.secondary).padding(.vertical, 12)
            }
            ForEach(manager.reports) { report in reportCard(report) }
        }
    }

    private func reportCard(_ report: ManagedDiagnoseReport) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Report " + String(report.id.prefix(8))).font(.headline)
            Text(report.id).font(.system(size: 10, design: .monospaced)).textSelection(.enabled)
            Text(report.createdAt.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary)
            if report.state == .unconfirmed { Text("Delivery unconfirmed · management credential saved").font(.callout).foregroundStyle(.orange) }
            if let expiry = report.expiresAt {
                Text("Report expires " + expiry.formatted(date: .abbreviated, time: .shortened)).font(.caption)
            }
            Text(report.contribute ? "Community review allowed" : "Private diagnostic report").font(.caption)
            if let expiry = report.linkExpiresAt {
                Text("Link expires " + expiry.formatted(date: .abbreviated, time: .shortened)).font(.caption)
            }
            if let url = manager.shareLinks[report.id], report.linkExpiresAt.map({ $0 > .now }) == true {
                Text(url.absoluteString).font(.system(size: 10, design: .monospaced)).textSelection(.enabled)
                Button("Copy share link") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(url.absoluteString, forType: .string)
                }
            }
            if report.state == .deleted {
                Text("Server deletion confirmed. Remove the remaining local credential.").font(.caption)
                Button("Finish local cleanup") { manager.clearDeletedEntry(report.id) }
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
        Button("Create link") { manager.createLink(for: report.id, hours: linkHours) }
            .disabled(!manager.isConfigured)
        Button("Revoke link") { manager.revokeLink(for: report.id) }
            .disabled(!manager.isConfigured)
        Button("Delete", role: .destructive) { deleteID = report.id }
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
        guard let sessionID, from <= through else { selectionError = "Choose an interval whose end follows its start."; return }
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
            selectionError = "Open the MakkuroScope app bundle to prepare a versioned report."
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
