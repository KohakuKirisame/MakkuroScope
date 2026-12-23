// SPDX-License-Identifier: AGPL-3.0-only

import SwiftUI
import Susuwatari
import ScopeCore
import Homura

struct DriveTestView: View {
    let compact: Bool
    @State private var model = DriveTestModel.shared
    @State private var pending: DriveTestSelection?
    @State private var deleting: DriveTestResult?
    @State private var clearHistory = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 5) {
                    Label("Storage test", systemImage: "externaldrive.badge.checkmark").font(.title2.bold())
                    Text("Measured file throughput · MB/s").foregroundStyle(.secondary)
                    Text("Results include the storage device, filesystem and connection. They do not measure a cable's rated bandwidth.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if compact {
                    Label("Choose Use Window to select a drive and start a test.", systemImage: "macwindow")
                        .font(.callout).padding(10).background(.teal.opacity(0.10), in: RoundedRectangle(cornerRadius: 9))
                } else {
                    setup
                }
                if model.running { running }
                if let issue = model.issue { Text(issue).font(.callout).foregroundStyle(.orange).textSelection(.enabled) }
                if let issue = model.historyIssue { Text(issue).font(.callout).foregroundStyle(.orange).textSelection(.enabled) }
                if let status = model.status { Label(status, systemImage: "checkmark.circle").font(.callout).foregroundStyle(.secondary) }
                if !compact { comparison }
                history
            }
            .padding(compact ? 14 : 20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .task { if !compact { model.refresh() } }
        .sheet(item: $pending) { selection in
            DriveTestConfirmation(selection: selection) {
                pending = nil
                model.startConfirmed(volume: selection.volume, bytes: selection.bytes)
            }
        }
        .confirmationDialog("Delete this test result?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
            Button("Delete result", role: .destructive) {
                if let deleting { model.delete(deleting.id) }
                deleting = nil
            }
        } message: { Text("This removes the local result. It does not access the tested volume.") }
        .confirmationDialog("Delete all local storage-test history?", isPresented: $clearHistory, titleVisibility: .visible) {
            Button("Delete all results", role: .destructive) { model.deleteAll() }
        } message: { Text("This cannot be undone. Tested volumes are not changed.") }
    }

    private var setup: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("External volume").font(.headline)
                Spacer()
                Button { model.refresh() } label: { Label("Refresh", systemImage: "arrow.clockwise") }
                    .disabled(model.refreshing || model.running)
            }
            Picker("Volume", selection: $model.selectedID) {
                Text(model.refreshing ? "Checking volumes…" : "Select an external volume").tag(String?.none)
                ForEach(model.volumes) { volume in
                    Text("\(volume.name) · \(volume.mountPath)").tag(Optional(volume.id))
                }
            }.disabled(model.running || model.refreshing)
            if let volume = model.selected {
                Text("\(volume.mountPath) · \(volume.fileSystem.uppercased()) · \(volume.connection)")
                    .font(.callout).textSelection(.enabled)
                Text("\(size(volume.availableBytes)) available · keeps \(size(DriveTest.reserveBytes(capacity: volume.capacityBytes))) free")
                    .font(.caption).foregroundStyle(.secondary)
                if !DriveTest.hasSpace(available: volume.availableBytes, bytes: model.bytes, reserve: DriveTest.reserveBytes(capacity: volume.capacityBytes)) {
                    Text("Choose a smaller test or free space on the selected volume.").font(.caption).foregroundStyle(.orange)
                }
            } else {
                Text(model.volumes.isEmpty && !model.refreshing
                     ? "No eligible volumes. Connect a writable external disk and refresh. Internal, network, disk-image and unverified devices are excluded."
                     : "Only writable local volumes with verified external physical storage appear here.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Picker("Test size", selection: $model.bytes) {
                    ForEach(DriveTest.allowedSizes, id: \.self) { Text(size($0)).tag($0) }
                }.fixedSize().disabled(model.running)
                Spacer()
                Button("Review test…") {
                    if let volume = model.selected { pending = .init(volume: volume, bytes: model.bytes) }
                }.buttonStyle(.borderedProminent).disabled(!model.canStart)
            }
            Text("Sequential write → full storage sync → read and verify. The test uses uncached I/O. Drive caches, other activity and verification time can affect the result.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(14).background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 12))
    }

    private var running: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(model.cancelling ? "Stopping safely…" : model.progress?.phase.rawValue ?? "Preparing").font(.headline)
                Spacer()
                Button("Cancel", role: .cancel) { model.cancel() }.disabled(model.cancelling)
            }
            Text(model.activeVolume ?? "External volume").lineLimit(2)
            ProgressView(value: model.progress?.fraction ?? 0)
            if let progress = model.progress, progress.phase == .writing || progress.phase == .reading {
                Text("\(size(progress.completedBytes)) / \(size(progress.totalBytes))").monospacedDigit().font(.caption)
            }
            Text("Keep the drive connected. Cancellation waits for the current I/O call and then removes this test's files. You can change pages while it runs.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(12).background(.teal.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
    }

    @ViewBuilder private var comparison: some View {
        if model.results.count >= 2 {
            VStack(alignment: .leading, spacing: 10) {
                Text("Compare results").font(.headline)
                comparisonPicker("Baseline", selection: $model.baselineID)
                comparisonPicker("Comparison", selection: $model.candidateID)
                if let comparison = model.comparison {
                    HStack(spacing: 24) {
                        delta("Write + sync", comparison.writeChangePercent)
                        delta("Read + verify", comparison.readChangePercent)
                    }
                    Text(comparison.comparable
                         ? "Change relative to the baseline. Test size and cache policy match. The filesystem, connection and workload may still differ."
                         : "Select two results with the same test size and cache policy to calculate a percentage change.")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("Choose two different results.").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func comparisonPicker(_ title: String, selection: Binding<UUID?>) -> some View {
        Picker(title, selection: selection) {
            Text("Select result").tag(UUID?.none)
            ForEach(model.results) { result in
                Text("\(result.volumeName) · \(result.date.formatted(date: .abbreviated, time: .standard)) · \(size(result.bytes))")
                    .tag(Optional(result.id))
            }
        }
    }

    private func delta(_ title: String, _ change: Double?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(change.map { String(format: "%+.1f%%", $0) } ?? "—").font(.title3.monospacedDigit())
        }
    }

    private var history: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Local history").font(.headline)
                Spacer()
                if !compact, !model.results.isEmpty || model.historyIssue != nil {
                    Button("Delete all…", role: .destructive) { clearHistory = true }.disabled(model.running)
                }
            }
            Text("Up to 100 completed tests are saved on this Mac.").font(.caption).foregroundStyle(.secondary)
            if model.results.isEmpty {
                Text("No completed tests yet.").foregroundStyle(.secondary).padding(.vertical, 8)
            }
            ForEach(model.results) { result in
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(result.volumeName).fontWeight(.semibold)
                            Text(result.date.formatted(date: .abbreviated, time: .standard)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if !compact {
                            Button(role: .destructive) { deleting = result } label: { Image(systemName: "trash") }
                                .help("Delete this local result").disabled(model.running || model.historyIssue != nil)
                        }
                    }
                    HStack(spacing: compact ? 14 : 30) {
                        rate("Write + sync", result.writeMBps)
                        rate("Read + verify", result.readMBps)
                    }
                    Text("\(size(result.bytes)) · \(result.fileSystem.uppercased()) · \(result.connection)")
                        .font(.caption).foregroundStyle(.secondary)
                    DisclosureGroup("Timing and method") {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(String(format: "Write %.3f s · sync %.3f s · read %.3f s", result.writeSeconds, result.syncSeconds, result.readSeconds))
                            Text(result.cachePolicy)
                            Text("Write throughput includes full sync. Read throughput includes byte verification. The repeated random block uses a unique offset per block. Hardware caching and data reduction may affect measurements.")
                        }.font(.caption).foregroundStyle(.secondary).textSelection(.enabled).padding(.top, 4)
                    }.font(.caption)
                }
                .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 10))
            }
        }
    }

    private func rate(_ title: String, _ value: Double) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(String(format: "%.1f MB/s", value)).font(compact ? .body.monospacedDigit() : .title3.monospacedDigit())
        }
    }

    private func size(_ bytes: UInt64) -> String { Metric.Unit.bytes.formatted(Double(bytes)) }
}

private struct DriveTestSelection: Identifiable {
    let id = UUID()
    let volume: DriveVolume
    let bytes: UInt64
}

private struct DriveTestConfirmation: View {
    let selection: DriveTestSelection
    let start: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var agreed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Run a storage test?").font(.title2.bold())
            Text(selection.volume.name).font(.headline)
            Text(selection.volume.mountPath).font(.callout).textSelection(.enabled)
            Text("This writes \(Metric.Unit.bytes.formatted(Double(selection.bytes))) into a new private folder, synchronizes it to storage, then reads every byte back. The test removes only its own temporary file and folder.")
            Text("Keep the drive connected and avoid other disk activity. Existing files are never opened for writing. An interrupted or disconnected test may leave its clearly named temporary folder for manual removal.")
                .font(.callout).foregroundStyle(.secondary)
            Toggle("I approve writing test data to this external volume.", isOn: $agreed)
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Start test") { start() }.buttonStyle(.borderedProminent).disabled(!agreed)
            }
        }.padding(24).frame(width: 460)
    }
}
