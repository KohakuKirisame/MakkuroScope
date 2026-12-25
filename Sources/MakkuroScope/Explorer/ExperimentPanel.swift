// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI
import Sibyl
import Susuwatari

struct ExperimentPanel: View {
    let model: ExplorerModel
    @State private var kind = LoadKind.cpu
    @State private var seconds = 10
    @State private var selectedID: String?
    @State private var pending: Selection?
    @State private var stopping = false
    @State private var responses: [SemanticInference.LoadResponse] = []
    @State private var resultKind: LoadKind?
    private let storage = DriveTestModel.shared

    private struct Selection {
        let kind: LoadKind
        let seconds: Int
        let volume: DriveVolume?
    }

    private var volume: DriveVolume? {
        guard kind == .externalStorage else { return nil }
        return storage.volumes.first { $0.id == selectedID }
    }

    private var hasSpace: Bool {
        guard let volume else { return false }
        return DriveTest.hasSpace(available: volume.availableBytes, bytes: DriveTest.readLoadBytes,
                                  reserve: DriveTest.reserveBytes(capacity: volume.capacityBytes))
    }

    var body: some View {
        GroupBox(tr("Controlled load experiment")) {
            VStack(alignment: .leading, spacing: 10) {
                if model.experimentRunning {
                    running
                } else {
                    setup
                    if let resultKind { results(resultKind) }
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(6)
        }
        .onChange(of: model.experimentRunning) { _, _ in stopping = false }
        .task(id: model.current?.id) {
            resultKind = nil
            guard let capture = model.current else { return }
            let result = await Task.detached(priority: .utility) {
                (capture.observations.last(where: { $0.experimentID != nil })?.loadKind,
                 SemanticInference.latestResponses(in: capture))
            }.value
            guard !Task.isCancelled else { return }
            resultKind = result.0
            responses = result.1
        }
        .confirmationDialog(tr("Run this load experiment?"), isPresented: Binding(
            get: { pending != nil }, set: { if !$0 { pending = nil } }
        ), titleVisibility: .visible, presenting: pending) { selection in
            Button(selection.volume == nil ? tr("Start test") : tr("Write 8 MiB and start")) {
                guard selection.kind == kind, selection.seconds == seconds else {
                    model.message = "The selection changed. Review the volume and confirm again."
                    return
                }
                if kind == .externalStorage {
                    guard !storage.refreshing, hasSpace, let target = selection.volume, let volume,
                          target.isSameMount(as: volume), target.name == volume.name,
                          target.capacityBytes == volume.capacityBytes else {
                        model.message = "The selection changed. Review the volume and confirm again."
                        return
                    }
                }
                model.beginExperiment(kind: selection.kind, seconds: selection.seconds, volume: selection.volume)
            }
            Button(tr("Cancel"), role: .cancel) {}
        } message: { selection in
            let drive = selection.volume.map { $0.name + " · " + $0.mountPath + "\n" } ?? ""
            Text(drive + description(selection.kind) + "\n" +
                 tr("3 s baseline, {0} s load, 3 s recovery. You can cancel at any time. High thermal pressure stops the test.", selection.seconds))
        }
    }

    private var setup: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker(tr("Load"), selection: $kind) {
                ForEach(LoadKind.allCases, id: \.self) { Text(translated($0.label)).tag($0) }
            }.pickerStyle(.segmented)
            Text(description(kind)).font(.caption).foregroundStyle(.secondary)
            if kind == .externalStorage { volumePicker }
            if storage.running {
                Text(tr("Wait for the running test to finish before starting another.")).font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Stepper(tr("{0} seconds of load", seconds), value: $seconds, in: 5...30, step: 5).fixedSize()
                Spacer()
                Button(tr("Start experiment…")) {
                    pending = Selection(kind: kind, seconds: seconds, volume: volume)
                }
                .disabled(model.busy || storage.running || (kind == .externalStorage && (storage.refreshing || !hasSpace)))
            }
        }
    }

    private var volumePicker: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Picker(tr("External volume"), selection: $selectedID) {
                    Text(storage.refreshing ? tr("Checking volumes…") : tr("Select an external volume")).tag(String?.none)
                    ForEach(storage.volumes) { volume in
                        Text(volume.name + " · " + volume.mountPath).tag(Optional(volume.id))
                    }
                }
                Button(tr("Refresh")) { selectedID = nil; storage.refresh() }
            }.disabled(storage.refreshing || storage.running)
            if let volume {
                Text(volume.mountPath + " · " + volume.connection + " · " + volume.fileSystem.uppercased())
                if !hasSpace {
                    Text(tr("Insufficient free space. The test reserves at least 1 GiB or 5% of the volume, whichever is larger."))
                        .foregroundStyle(.orange)
                }
            } else if storage.volumes.isEmpty && !storage.refreshing {
                Text(tr("Connect a writable external drive or SD card. Internal disks, network volumes and disk images are excluded."))
            }
        }.font(.caption)
            .onAppear { selectedID = nil }
            .onChange(of: storage.volumes) { previous, current in
                guard let selectedID else { return }
                let old = previous.first { $0.id == selectedID }
                if let old, current.contains(where: { $0.isSameMount(as: old) }) { return }
                self.selectedID = nil
            }
            .refreshDriveVolumesOnChange()
    }

    private var running: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                if stopping { Text(tr("Stopping safely…")) }
                else if let progress = model.progress {
                    Text("\(translated(progress.kind.label)) · \(translated(progress.phase)) · \(progress.elapsedSeconds)/\(progress.totalSeconds) s")
                        .monospacedDigit()
                } else { Text(tr("Preparing")) }
                Spacer()
                Button(tr("Cancel"), role: .cancel) { stopping = true; model.cancelExperiment() }.disabled(stopping)
            }
            if let progress = model.progress {
                ProgressView(value: Double(progress.elapsedSeconds), total: Double(progress.totalSeconds))
                if progress.kind == .externalStorage {
                    Text(tr("Keep the drive connected until cleanup finishes.")).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func description(_ kind: LoadKind) -> String {
        switch kind {
        case .cpu: tr("One CPU worker performs floating-point calculations.")
        case .gpu: tr("Metal runs a compute kernel on the default GPU.")
        case .memory: tr("Read and write two memory buffers totaling 64 MiB.")
        case .externalStorage: tr("Write one temporary 8 MiB file, repeatedly read and verify it without the system cache, then remove it.")
        }
    }

    private func results(_ kind: LoadKind) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Divider()
            Text(tr("Latest {0} experiment · {1} responsive fields", translated(kind.label), responses.count)).font(.subheadline.bold())
            if responses.isEmpty {
                Text(tr("No sustained change followed by recovery was detected.")).font(.caption).foregroundStyle(.secondary)
            } else {
                Text(tr("Baseline → load → recovery means. Counters use rates per second. Select a field to review the evidence."))
                    .font(.caption).foregroundStyle(.secondary)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(responses) { row in
                            Button { model.revealField(row.id) } label: {
                                HStack {
                                    if row.field.needsInterpretation { Image(systemName: "questionmark.circle") }
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(row.field.key).lineLimit(1).truncationMode(.middle)
                                        Text(row.field.nodeID + (row.suggestion.map { " · " + translated($0) } ?? ""))
                                            .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                    Spacer()
                                    Text([row.baseline, row.load, row.recovery].map { String(format: "%.4g", $0) }
                                        .joined(separator: " → ") + (row.field.unit.map { " " + $0 } ?? "") +
                                        (row.field.isCounter ? "/s" : "")).monospacedDigit()
                                    Image(systemName: "chevron.right").foregroundStyle(.secondary)
                                }.padding(5).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }
                }.frame(height: min(196, CGFloat(responses.count) * 46)).font(.caption)
            }
        }
    }
}
