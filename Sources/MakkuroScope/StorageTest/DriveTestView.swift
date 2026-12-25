// SPDX-License-Identifier: AGPL-3.0-only

import AppKit
import Combine
import SwiftUI
import Susuwatari
import ScopeCore
import Homura

extension View {
    /// Only observe mounted volumes while a volume picker is visible.
    @MainActor
    func refreshDriveVolumesOnChange() -> some View {
        let center = NSWorkspace.shared.notificationCenter
        let changes = center.publisher(for: NSWorkspace.didMountNotification)
            .merge(with: center.publisher(for: NSWorkspace.didUnmountNotification),
                   center.publisher(for: NSWorkspace.didRenameVolumeNotification))
            .receive(on: DispatchQueue.main)
        return self
            .onAppear { DriveTestModel.shared.refresh() }
            .onReceive(changes) { _ in DriveTestModel.shared.refresh() }
    }
}

@MainActor
private extension DriveTestMode {
    var title: String {
        switch self {
        case .sequential: tr("Sequential")
        case .random: tr("Random 4 KiB")
        case .latency: tr("Latency 4 KiB")
        }
    }

    var method: String {
        switch self {
        case .sequential:
            tr("Sequential write → full storage sync → read and verify. The test uses uncached I/O. Drive caches, other activity and verification time can affect the result.")
        case .random:
            tr("Random 4 KiB I/O, QD1. Sync once after all writes. Per-operation latency excludes sync and verification.")
        case .latency:
            tr("Random 4 KiB I/O, QD1. Write latency includes a full sync after each write. Read latency excludes verification. Lower latency is better.")
        }
    }

    func totalWrites(for bytes: UInt64) -> String {
        let total = self == .sequential ? bytes : 2 * bytes
        return tr("{0} written in total", Metric.Unit.bytes.formatted(Double(total)))
    }
}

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
                    Text(tr("Throughput · IOPS · latency")).foregroundStyle(.secondary)
                    Text(tr("Results include the storage device, filesystem and connection. They do not measure a cable's rated bandwidth."))
                        .font(.caption).foregroundStyle(.secondary)
                }
                if compact {
                    Label(tr("Choose Use Window to select a drive and start a test."), systemImage: "macwindow")
                        .font(.callout).padding(10).background(Palette.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 9))
                } else {
                    setup.refreshDriveVolumesOnChange()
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
        .sheet(item: $pending) { selection in
            DriveTestConfirmation(model: model, selection: selection) {
                pending = nil
                model.startConfirmed(volume: selection.volume, bytes: selection.bytes, mode: selection.mode)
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
                if !model.hasSpace {
                    Text(tr("Choose a smaller test or free space on the selected volume.")).font(.caption).foregroundStyle(.orange)
                }
            } else {
                Text(model.volumes.isEmpty && !model.refreshing
                     ? tr("Connect a writable external drive or SD card. Internal disks, network volumes and disk images are excluded.")
                     : tr("Only verified writable external drives and removable SD cards appear here."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Picker(tr("Test mode"), selection: $model.mode) {
                ForEach(DriveTestMode.allCases, id: \.self) { mode in
                    Text(mode.title).tag(mode)
                }
            }.pickerStyle(.segmented).disabled(model.running)
            HStack {
                Picker(tr("Test size"), selection: $model.bytes) {
                    ForEach(model.mode.allowedSizes, id: \.self) { Text(size($0)).tag($0) }
                }.fixedSize().disabled(model.running)
                if model.mode != .sequential {
                    Text(model.mode.totalWrites(for: model.bytes)).font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Button(tr("Review test…")) {
                    if let volume = model.selected {
                        pending = .init(volume: volume, bytes: model.bytes, mode: model.mode)
                    }
                }.buttonStyle(.borderedProminent).disabled(!model.canStart)
            }
            Text(model.mode.method).font(.caption).foregroundStyle(.secondary)
        }
        .padding(14).background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 12))
    }

    private var phase: String {
        if model.cancelling { return tr("Stopping safely…") }
        guard let progress = model.progress else { return tr("Preparing") }
        return progress.phase == .seeding ? tr("Preparing test data") : translated(progress.phase.rawValue)
    }

    private var running: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(phase).font(.headline)
                Spacer()
                Button(tr("Cancel"), role: .cancel) { model.cancel() }.disabled(model.cancelling)
            }
            Text("\(model.mode.title) · \(model.activeVolume ?? tr("External volume"))").lineLimit(2)
            ProgressView(value: model.progress?.fraction ?? 0)
            if let progress = model.progress, progress.phase == .seeding || progress.phase == .writing || progress.phase == .reading {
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
                    if comparison.comparable {
                        let sequential = comparison.candidate.mode == .sequential
                        HStack(spacing: 24) {
                            delta(sequential ? tr("Write + sync") : tr("Write IOPS"), comparison.writeChangePercent)
                            delta(sequential ? tr("Read + verify") : tr("Read IOPS"), comparison.readChangePercent)
                            if !sequential {
                                delta(tr("Mean write latency"), comparison.writeLatencyChangePercent)
                                delta(tr("Mean read latency"), comparison.readLatencyChangePercent)
                            }
                        }
                        Text(sequential
                             ? tr("Change relative to the baseline. Test size and cache policy match. The filesystem, connection and workload may still differ.")
                             : tr("Changes relative to the baseline. Higher IOPS and lower latency are better."))
                            .font(.caption).foregroundStyle(.secondary)
                    } else {
                        Text(tr("Choose results with the same test mode, size and cache policy."))
                            .font(.caption).foregroundStyle(.secondary)
                    }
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
                Text("\(result.volumeName) · \(result.mode.title) · \(size(result.bytes)) · \(localDate(result.date, date: .abbreviated, time: .standard))")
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
        LazyVStack(alignment: .leading, spacing: 10) {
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
                    Text("\(result.mode.title) · \(size(result.bytes)) · \(result.fileSystem.uppercased()) · \(result.connection)")
                        .font(.caption).foregroundStyle(.secondary)
                    measurements(result)
                    timing(result)
                }
                .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 10))
            }
        }
    }

    private func measurements(_ result: DriveTestResult) -> some View {
        HStack(alignment: .top, spacing: compact ? 14 : 30) {
            switch result.mode {
            case .sequential:
                reading(tr("Write + sync"), throughput(result.writeMBps))
                reading(tr("Read + verify"), throughput(result.readMBps))
            case .random:
                reading(tr("Write + sync"), iops(result.writeIOPS), detail: throughput(result.writeMBps))
                reading(tr("Read + verify"), iops(result.readIOPS), detail: throughput(result.readMBps))
            case .latency:
                reading(tr("Mean write latency"), latency(result.metrics?.write.meanMS),
                        detail: result.metrics.map { "P95 " + latency($0.write.p95MS) })
                reading(tr("Mean read latency"), latency(result.metrics?.read.meanMS),
                        detail: result.metrics.map { "P95 " + latency($0.read.p95MS) })
            }
        }
    }

    private func reading(_ title: String, _ value: String, detail: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(compact ? .body.monospacedDigit() : .title3.monospacedDigit())
            if let detail { Text(detail).font(.caption.monospacedDigit()).foregroundStyle(.secondary) }
        }
    }

    private func timing(_ result: DriveTestResult) -> some View {
        DisclosureGroup(tr("Timing and method")) {
            VStack(alignment: .leading, spacing: 5) {
                if let metrics = result.metrics {
                    Text(tr("{0} operations per direction", metrics.operations) + " · " + result.mode.totalWrites(for: result.bytes))
                    Grid(alignment: .trailing, horizontalSpacing: 12, verticalSpacing: 3) {
                        metricRow("4 KiB · QD1", tr("Write"), tr("Read")).fontWeight(.semibold)
                        metricRow(tr("Mean"), latency(metrics.write.meanMS), latency(metrics.read.meanMS))
                        metricRow("P50", latency(metrics.write.p50MS), latency(metrics.read.p50MS))
                        metricRow("P95", latency(metrics.write.p95MS), latency(metrics.read.p95MS))
                        metricRow("P99", latency(metrics.write.p99MS), latency(metrics.read.p99MS))
                        if result.mode == .latency {
                            metricRow("IOPS", iops(result.writeIOPS), iops(result.readIOPS))
                            metricRow("MB/s", throughput(result.writeMBps), throughput(result.readMBps))
                        }
                    }.monospacedDigit()
                }
                Text(String(format: tr("Write %.3f s · sync %.3f s · read %.3f s"), result.writeSeconds, result.syncSeconds, result.readSeconds))
                Text(translated(result.cachePolicy))
                if result.mode == .sequential {
                    Text(tr("Write throughput includes full sync. Read throughput includes byte verification. The repeated random block uses a unique offset per block. Hardware caching and data reduction may affect measurements."))
                } else {
                    Text(result.mode.method)
                    Text(tr("IOPS and MB/s include write synchronization and read verification. Initial file preparation is excluded."))
                }
            }.font(.caption).foregroundStyle(.secondary).textSelection(.enabled).padding(.top, 4)
        }.font(.caption)
    }

    private func metricRow(_ title: String, _ write: String, _ read: String) -> some View {
        GridRow {
            Text(title).gridColumnAlignment(.leading)
            Text(write)
            Text(read)
        }
    }

    private func iops(_ value: Double?) -> String {
        value.map { String(format: "%.1f IOPS", $0) } ?? "—"
    }

    private func latency(_ value: Double?) -> String {
        value.map { String(format: "%.3f ms", $0) } ?? "—"
    }

    private func throughput(_ value: Double) -> String {
        String(format: value < 1 ? "%.3f MB/s" : "%.1f MB/s", value)
    }

    private func size(_ bytes: UInt64) -> String { Metric.Unit.bytes.formatted(Double(bytes)) }
}

private struct DriveTestSelection: Identifiable {
    let id = UUID()
    let volume: DriveVolume
    let bytes: UInt64
    let mode: DriveTestMode
}

private struct DriveTestConfirmation: View {
    let model: DriveTestModel
    let selection: DriveTestSelection
    let start: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var agreed = false

    var body: some View {
        let matches = model.matchesSelection(volume: selection.volume, bytes: selection.bytes, mode: selection.mode)
        let fileSize = Metric.Unit.bytes.formatted(Double(selection.bytes))
        VStack(alignment: .leading, spacing: 14) {
            Text(tr("Run a storage test?")).font(.title2.bold())
            Text(selection.volume.name).font(.headline)
            Text(selection.volume.mountPath).font(.callout).textSelection(.enabled)
            Text("\(selection.mode.title) · \(selection.mode.totalWrites(for: selection.bytes))").fontWeight(.semibold)
            if selection.mode == .sequential {
                Text(tr("This writes {0} into a new private folder, synchronizes it to storage, then reads every byte back. The test removes only its own temporary file and folder.", fileSize))
            } else {
                Text(tr("The test writes a {0} file sequentially in a new private folder, syncs it, then overwrites every block once in random order. It reads and verifies the entire file and removes only its own file and folder.", fileSize))
                Text(selection.mode.method).font(.callout).foregroundStyle(.secondary)
            }
            Text(tr("Keep the drive connected and avoid other disk activity. Existing files are never opened for writing. An interrupted or disconnected test may leave its clearly named temporary folder for manual removal."))
                .font(.callout).foregroundStyle(.secondary)
            Toggle(tr("I approve writing test data to this external volume."), isOn: $agreed)
            if model.refreshing {
                Text(tr("Checking volumes…")).foregroundStyle(.secondary)
            } else if !matches {
                Text(tr("The selection changed. Review the volume and confirm again.")).foregroundStyle(.orange)
            } else if !model.hasSpace {
                Text(tr("Choose a smaller test or free space on the selected volume.")).foregroundStyle(.orange)
            }
            HStack {
                Button(tr("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(tr("Start test")) { start() }.buttonStyle(.borderedProminent)
                    .disabled(!agreed || !matches || !model.canStart)
            }
        }.padding(24).frame(width: 460)
    }
}
