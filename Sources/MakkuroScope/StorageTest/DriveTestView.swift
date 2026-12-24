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
                    Label(tr("Storage test"), systemImage: "externaldrive.badge.checkmark").font(.title2.bold())
                    Text(tr("Measured file throughput · MB/s")).foregroundStyle(.secondary)
                    Text(tr("Results include the storage device, filesystem and connection. They do not measure a cable's rated bandwidth."))
                        .font(.caption).foregroundStyle(.secondary)
                }
                if compact {
                    Label(tr("Choose Use Window to select a drive and start a test."), systemImage: "macwindow")
                        .font(.callout).padding(10).background(Palette.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 9))
                } else {
                    setup
                }
                if model.running { running }
                if let issue = model.issue { Text(translated(issue)).font(.callout).foregroundStyle(.orange).textSelection(.enabled) }
                if let issue = model.historyIssue { Text(translated(issue)).font(.callout).foregroundStyle(.orange).textSelection(.enabled) }
                if let status = model.status { Label(translated(status), systemImage: "checkmark.circle").font(.callout).foregroundStyle(.secondary) }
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
        .confirmationDialog(tr("Delete this test result?"), isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
            Button(tr("Delete result"), role: .destructive) {
                if let deleting { model.delete(deleting.id) }
                deleting = nil
            }
        } message: { Text(tr("This removes the local result. It does not access the tested volume.")) }
        .confirmationDialog(tr("Delete all local storage-test history?"), isPresented: $clearHistory, titleVisibility: .visible) {
            Button(tr("Delete all results"), role: .destructive) { model.deleteAll() }
        } message: { Text(tr("This cannot be undone. Tested volumes are not changed.")) }
    }

    private var setup: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(tr("External volume")).font(.headline)
                Spacer()
                Button { model.refresh() } label: { Label(tr("Refresh"), systemImage: "arrow.clockwise") }
                    .disabled(model.refreshing || model.running)
            }
            Picker(tr("Volume"), selection: $model.selectedID) {
                Text(model.refreshing ? tr("Checking volumes…") : tr("Select an external volume")).tag(String?.none)
                ForEach(model.volumes) { volume in
                    Text("\(volume.name) · \(volume.mountPath)").tag(Optional(volume.id))
                }
            }.disabled(model.running || model.refreshing)
            if let volume = model.selected {
                Text("\(volume.mountPath) · \(volume.fileSystem.uppercased()) · \(volume.connection)")
                    .font(.callout).textSelection(.enabled)
                Text(tr("{0} available · keeps {1} free", size(volume.availableBytes), size(DriveTest.reserveBytes(capacity: volume.capacityBytes))))
                    .font(.caption).foregroundStyle(.secondary)
                if !DriveTest.hasSpace(available: volume.availableBytes, bytes: model.bytes, reserve: DriveTest.reserveBytes(capacity: volume.capacityBytes)) {
                    Text(tr("Choose a smaller test or free space on the selected volume.")).font(.caption).foregroundStyle(.orange)
                }
            } else {
                Text(model.volumes.isEmpty && !model.refreshing
                     ? tr("No eligible volumes. Connect a writable external disk and refresh. Internal, network, disk-image and unverified devices are excluded.")
                     : tr("Only writable local volumes with verified external physical storage appear here."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Picker(tr("Test size"), selection: $model.bytes) {
                    ForEach(DriveTest.allowedSizes, id: \.self) { Text(size($0)).tag($0) }
                }.fixedSize().disabled(model.running)
                Spacer()
                Button(tr("Review test…")) {
                    if let volume = model.selected { pending = .init(volume: volume, bytes: model.bytes) }
                }.buttonStyle(.borderedProminent).disabled(!model.canStart)
            }
            Text(tr("Sequential write → full storage sync → read and verify. The test uses uncached I/O. Drive caches, other activity and verification time can affect the result."))
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(14).background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 12))
    }

    private var running: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(model.cancelling ? tr("Stopping safely…") : model.progress.map { translated($0.phase.rawValue) } ?? tr("Preparing")).font(.headline)
                Spacer()
                Button(tr("Cancel"), role: .cancel) { model.cancel() }.disabled(model.cancelling)
            }
            Text(model.activeVolume ?? tr("External volume")).lineLimit(2)
            ProgressView(value: model.progress?.fraction ?? 0)
            if let progress = model.progress, progress.phase == .writing || progress.phase == .reading {
                Text("\(size(progress.completedBytes)) / \(size(progress.totalBytes))").monospacedDigit().font(.caption)
            }
            Text(tr("Keep the drive connected. Cancellation waits for the current I/O call and then removes this test's files. You can change pages while it runs."))
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(12).background(Palette.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
    }

    @ViewBuilder private var comparison: some View {
        if model.results.count >= 2 {
            VStack(alignment: .leading, spacing: 10) {
                Text(tr("Compare results")).font(.headline)
                comparisonPicker(tr("Baseline"), selection: $model.baselineID)
                comparisonPicker(tr("Comparison"), selection: $model.candidateID)
                if let comparison = model.comparison {
                    HStack(spacing: 24) {
                        delta(tr("Write + sync"), comparison.writeChangePercent)
                        delta(tr("Read + verify"), comparison.readChangePercent)
                    }
                    Text(comparison.comparable
                         ? tr("Change relative to the baseline. Test size and cache policy match. The filesystem, connection and workload may still differ.")
                         : tr("Select two results with the same test size and cache policy to calculate a percentage change."))
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text(tr("Choose two different results.")).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func comparisonPicker(_ title: String, selection: Binding<UUID?>) -> some View {
        Picker(title, selection: selection) {
            Text(tr("Select result")).tag(UUID?.none)
            ForEach(model.results) { result in
                Text("\(result.volumeName) · \(localDate(result.date, date: .abbreviated, time: .standard)) · \(size(result.bytes))")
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
                Text(tr("Local history")).font(.headline)
                Spacer()
                if !compact, !model.results.isEmpty || model.historyIssue != nil {
                    Button(tr("Delete all…"), role: .destructive) { clearHistory = true }.disabled(model.running)
                }
            }
            Text(tr("Up to 100 completed tests are saved on this Mac.")).font(.caption).foregroundStyle(.secondary)
            if model.results.isEmpty {
                Text(tr("No completed tests yet.")).foregroundStyle(.secondary).padding(.vertical, 8)
            }
            ForEach(model.results) { result in
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(result.volumeName).fontWeight(.semibold)
                            Text(localDate(result.date, date: .abbreviated, time: .standard)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if !compact {
                            Button(role: .destructive) { deleting = result } label: { Image(systemName: "trash") }
                                .help(tr("Delete this local result")).disabled(model.running || model.historyIssue != nil)
                        }
                    }
                    HStack(spacing: compact ? 14 : 30) {
                        rate(tr("Write + sync"), result.writeMBps)
                        rate(tr("Read + verify"), result.readMBps)
                    }
                    Text("\(size(result.bytes)) · \(result.fileSystem.uppercased()) · \(result.connection)")
                        .font(.caption).foregroundStyle(.secondary)
                    DisclosureGroup(tr("Timing and method")) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(String(format: tr("Write %.3f s · sync %.3f s · read %.3f s"), result.writeSeconds, result.syncSeconds, result.readSeconds))
                            Text(translated(result.cachePolicy))
                            Text(tr("Write throughput includes full sync. Read throughput includes byte verification. The repeated random block uses a unique offset per block. Hardware caching and data reduction may affect measurements."))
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
            Text(tr("Run a storage test?")).font(.title2.bold())
            Text(selection.volume.name).font(.headline)
            Text(selection.volume.mountPath).font(.callout).textSelection(.enabled)
            Text(tr("This writes {0} into a new private folder, synchronizes it to storage, then reads every byte back. The test removes only its own temporary file and folder.", Metric.Unit.bytes.formatted(Double(selection.bytes))))
            Text(tr("Keep the drive connected and avoid other disk activity. Existing files are never opened for writing. An interrupted or disconnected test may leave its clearly named temporary folder for manual removal."))
                .font(.callout).foregroundStyle(.secondary)
            Toggle(tr("I approve writing test data to this external volume."), isOn: $agreed)
            HStack {
                Button(tr("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(tr("Start test")) { start() }.buttonStyle(.borderedProminent).disabled(!agreed)
            }
        }.padding(24).frame(width: 460)
    }
}
