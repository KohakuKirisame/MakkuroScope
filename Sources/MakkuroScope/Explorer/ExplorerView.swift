// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI
import ScopeCore
import Sibyl
import Rebellion

struct ExplorerView: View {
    let snapshot: Snapshot
    let compact: Bool
    @State private var model = ExplorerModel()
    @State private var page = "Explore"
    @State private var probeService = InterfaceExplorer.allowedServices[0]
    @State private var probeKey = ""
    @State private var duration = 10
    @State private var confirmLoad = false
    @State private var beforeID: UUID?
    @State private var afterID: UUID?
    @State private var deleteCaptureID: UUID?
    @State private var deleteRecordID: UUID?
    @State private var matrixSearch = ""
    @State private var statusFilter = "All states"
    @State private var changeFilter = "All changes"

    var body: some View {
        Group {
            if compact {
                VStack(alignment: .leading, spacing: 10) {
                    Label("Hardware explorer", systemImage: "point.3.connected.trianglepath.dotted").font(.headline)
                    Text("Inspect hardware properties, compare system builds and manage compatibility evidence.")
                        .font(.caption).foregroundStyle(.secondary)
                    Text("Use Window to open the explorer.").font(.caption.weight(.medium))
                }.padding()
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        header
                        Picker("Workspace", selection: $page) {
                            ForEach(["Explore", "Captures & differences", "Compatibility"], id: \.self) { Text($0) }
                        }.pickerStyle(.segmented)
                        if let message = model.message {
                            HStack(alignment: .top) {
                                Image(systemName: "info.circle")
                                Text(message).font(.caption).textSelection(.enabled)
                                Spacer()
                                Button { model.message = nil } label: { Image(systemName: "xmark") }.buttonStyle(.plain)
                            }.padding(10).background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
                        }
                        switch page {
                        case "Captures & differences": capturePage
                        case "Compatibility": compatibilityPage
                        default: explorePage
                        }
                    }.padding(18)
                }
                .task { await model.readLibrary(); if model.current == nil { model.refresh(snapshot) } }
                .onDisappear { model.cancelExperiment() }
                .confirmationDialog("Run a single-worker CPU experiment?", isPresented: $confirmLoad, titleVisibility: .visible) {
                    Button("Start \(duration)-second CPU load") { model.beginExperiment(seconds: duration) }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("This uses one CPU worker for \(duration) seconds, plus 3 seconds of baseline and 3 seconds of recovery. The Mac may warm up. Cancel at any time; elevated thermal pressure stops the experiment.")
                }
                .confirmationDialog("Delete this saved capture?", isPresented: Binding(get: { deleteCaptureID != nil }, set: { if !$0 { deleteCaptureID = nil } })) {
                    Button("Delete capture", role: .destructive) { if let id = deleteCaptureID { model.delete(id) }; deleteCaptureID = nil }
                }
                .confirmationDialog("Delete this compatibility record?", isPresented: Binding(get: { deleteRecordID != nil }, set: { if !$0 { deleteRecordID = nil } })) {
                    Button("Delete record", role: .destructive) { if let id = deleteRecordID { model.deleteRecord(id) }; deleteRecordID = nil }
                }
            }
        }
    }
    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Hardware explorer").font(.title2.bold())
                    Text(model.current?.context.label ?? "Named hardware properties and local evidence")
                        .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                }
                Spacer()
                Button { model.refresh(snapshot) } label: {
                    Label(model.busy ? "Reading…" : "Capture this Mac", systemImage: "arrow.clockwise")
                }.disabled(model.busy || model.experimentRunning)
            }
            if let current = model.current {
                Text("\(current.fields.count) fields · \(current.nodes.count) service instances · \(current.capturedAt.formatted(date: .abbreviated, time: .standard))")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
    private var explorePage: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                TextField("Search properties, meaning or source", text: $model.search).textFieldStyle(.roundedBorder)
                Picker("Service", selection: $model.service) { ForEach(model.services, id: \.self) { Text($0) } }.labelsHidden().frame(maxWidth: 240)
                Toggle("Unknown", isOn: $model.unknownOnly).toggleStyle(.checkbox)
            }
            HStack(alignment: .top, spacing: 16) {
                fieldBrowser.frame(minWidth: 220, maxWidth: 290)
                fieldDetail.frame(maxWidth: .infinity, alignment: .leading)
            }
            experimentSection
            DisclosureGroup("Additional named property") {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Query a known property name on a permitted hardware service. Numeric members and types are retained; identifying fields are excluded.")
                        .font(.caption).foregroundStyle(.secondary)
                    HStack {
                        Picker("Service", selection: $probeService) {
                            ForEach(InterfaceExplorer.allowedServices, id: \.self) { Text($0) }
                        }.labelsHidden().frame(maxWidth: 240)
                        TextField("Property name", text: $probeKey).textFieldStyle(.roundedBorder)
                        Button("Add & capture") {
                            let key = probeKey.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard InterfacePrivacy.safeKey(key), !key.isEmpty else { model.message = "Enter a nonidentifying property name."; return }
                            let probe = InterfaceProbe(service: probeService, key: key)
                            if !model.probes.contains(probe) { model.probes.append(probe) }
                            model.refresh(snapshot); probeKey = ""
                        }.disabled(model.busy || model.experimentRunning || model.probes.count >= 64)
                    }
                    ForEach(model.probes, id: \.self) { probe in
                        HStack {
                            Text(probe.service + " · " + probe.key).font(.caption)
                            Button("Remove") { model.probes.removeAll { $0 == probe } }.buttonStyle(.borderless)
                        }
                    }
                }.padding(.top, 8)
            }
            if let current = model.current {
                DisclosureGroup("Capture coverage") {
                    VStack(alignment: .leading, spacing: 5) { ForEach(current.notices, id: \.self) { Text($0).font(.caption).foregroundStyle(.secondary) } }.padding(.top, 8)
                }
            }
            saveBar
        }
    }
    private var fieldBrowser: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("\(model.filteredFields.count) matching fields").font(.caption).foregroundStyle(.secondary)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 3) {
                    ForEach(model.filteredFields) { field in
                        Button { model.selectedFieldID = field.id } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(alignment: .top) {
                                    Text(field.key).font(.system(.caption, design: .monospaced)).lineLimit(3)
                                    Spacer(minLength: 4)
                                    if field.meaning == nil { Image(systemName: "questionmark.circle").foregroundStyle(.secondary) }
                                    if model.comparison?.changes.contains(where: { $0.fieldID == field.id && $0.kind == .added }) == true {
                                        Text("NEW").font(.system(size: 9, weight: .bold)).foregroundStyle(.green)
                                    }
                                }
                                Text(field.value.label + (field.unit.map { " " + $0 } ?? "")).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                            }.frame(maxWidth: .infinity, alignment: .leading).padding(7)
                                .background(model.selectedFieldID == field.id ? Color.accentColor.opacity(0.13) : Color.clear,
                                            in: RoundedRectangle(cornerRadius: 6))
                        }.buttonStyle(.plain)
                    }
                }
            }.frame(height: 340)
        }
    }
    private var fieldDetail: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let field = model.selectedField, let current = model.current {
                Text(field.key).font(.headline).textSelection(.enabled)
                Text(field.value.label).font(.system(.title3, design: .monospaced)).textSelection(.enabled)
                detailLine("Type", field.value.kind.rawValue)
                detailLine("Unit", field.unit ?? "Unknown")
                detailLine("Source", field.source)
                if let node = current.nodes.first(where: { $0.id == field.nodeID }) {
                    detailLine("Class", node.registryClass)
                    detailLine("Scope", node.scope)
                    if !node.ancestry.isEmpty {
                        DisclosureGroup("Class hierarchy") {
                            Text((node.ancestry + [node.registryClass]).joined(separator: " → "))
                                .font(.caption).foregroundStyle(.secondary).textSelection(.enabled).padding(.top, 4)
                        }
                    }
                }
                Divider()
                Text("Interpretation & evidence").font(.subheadline.bold())
                if model.candidates.isEmpty {
                    Text("Unknown. The available observations do not support a semantic candidate.").font(.caption).foregroundStyle(.secondary)
                }
                ForEach(model.candidates) { candidate in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(candidate.meaning + " · " + candidate.confidence.rawValue + " confidence").font(.caption.bold())
                        Text("Unit: " + (candidate.unit ?? "Unknown")).font(.caption)
                        ForEach(Array(candidate.evidence.enumerated()), id: \.offset) { _, evidence in
                            Text(evidence.detail + " Source: " + evidence.source).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                        }
                    }.padding(8).frame(maxWidth: .infinity, alignment: .leading).background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
                }
                DisclosureGroup("Pair with a reference measurement") { referenceEditor(field) }
                Button("Add compatibility evidence") { model.prepareRecord(); page = "Compatibility" }
            } else {
                Text("Select a property to inspect its type, scope and supporting evidence.").foregroundStyle(.secondary)
            }
        }
    }
    private func detailLine(_ name: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(name).foregroundStyle(.secondary).frame(width: 50, alignment: .leading)
            Text(value).textSelection(.enabled)
        }.font(.caption)
    }
    private func referenceEditor(_ field: InterfaceField) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Enter a simultaneous reading from a reference instrument. The current raw value is paired with it. Calibration needs five or more varying pairs.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                TextField("Reference value", text: $model.referenceValue)
                TextField("Unit, e.g. W", text: $model.referenceUnit).frame(width: 110)
            }
            TextField("Measured quantity", text: $model.referenceMeaning)
            TextField("Instrument or reference source", text: $model.referenceSource)
            Button("Add pair") { model.addReference() }.disabled(field.value.numeric == nil)
            ForEach(model.current?.references.filter { $0.fieldID == field.id } ?? []) { reference in
                HStack {
                    Text("\(reference.rawValue, specifier: "%.4g") → \(reference.referenceValue, specifier: "%.4g") \(reference.unit)").font(.caption)
                    Spacer()
                    Button("Remove") { model.removeReference(reference.id) }.buttonStyle(.borderless)
                }
            }
        }.textFieldStyle(.roundedBorder).padding(.top, 8)
    }
    private var experimentSection: some View {
        GroupBox("Controlled CPU response") {
            VStack(alignment: .leading, spacing: 8) {
                Text("Capture a baseline, one CPU worker and recovery. Evidence describes observed responses; exact meanings require independent reference measurements.")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Stepper("\(duration) seconds of load", value: $duration, in: 5...30, step: 5)
                        .disabled(model.experimentRunning).frame(maxWidth: 230)
                    Spacer()
                    if model.experimentRunning {
                        if let progress = model.progress {
                            Text("\(progress.phase.capitalized) · \(progress.elapsedSeconds)/\(progress.totalSeconds)s").font(.caption)
                        }
                        Button("Cancel", role: .cancel) { model.cancelExperiment() }
                    } else {
                        Button("Start experiment…") { confirmLoad = true }.disabled(model.busy)
                    }
                }
            }.padding(5)
        }
    }
    private var saveBar: some View {
        HStack {
            TextField("Capture name", text: $model.title).textFieldStyle(.roundedBorder)
            Button("Save locally") { model.save() }.disabled(model.current == nil || model.experimentRunning)
            Button("Export JSON…") { model.exportCurrent() }.disabled(model.current == nil)
        }
    }
    private var capturePage: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Saved interface captures").font(.headline)
                Spacer()
                Button("Import JSON…") { model.importDocument() }
                Button("Refresh library") { Task { await model.readLibrary() } }
            }
            saveBar
            if model.captures.isEmpty { Text("Save a capture on each Mac or system build, then import the JSON documents here.").font(.caption).foregroundStyle(.secondary) }
            ForEach(model.captures) { capture in
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(capture.title).font(.subheadline.bold())
                        Text(capture.context.label).font(.caption).foregroundStyle(.secondary)
                        Text("\(capture.capturedAt.formatted()) · \(capture.fieldCount) fields").font(.caption2).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Open") { model.load(capture.id); page = "Explore" }
                    Button("Delete", role: .destructive) { deleteCaptureID = capture.id }
                }.padding(10).background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
            }
            if model.captures.count >= 2 {
                Divider()
                HStack {
                    Picker("Before", selection: $beforeID) {
                        Text("Choose capture").tag(Optional<UUID>.none)
                        ForEach(model.captures) { Text($0.title + " · " + ($0.context.build ?? $0.context.osVersion)).tag(Optional($0.id)) }
                    }
                    Picker("After", selection: $afterID) {
                        Text("Choose capture").tag(Optional<UUID>.none)
                        ForEach(model.captures) { Text($0.title + " · " + ($0.context.build ?? $0.context.osVersion)).tag(Optional($0.id)) }
                    }
                    Button("Compare") { if let beforeID, let afterID { model.compare(beforeID, afterID) } }
                        .disabled(beforeID == nil || afterID == nil || beforeID == afterID)
                }
            }
            if let comparison = model.comparison {
                HStack {
                    Text("\(comparison.changes.count) interface changes").font(.headline)
                    Spacer()
                    Picker("Filter", selection: $changeFilter) {
                        Text("All changes").tag("All changes")
                        ForEach(InterfaceChangeKind.allCases, id: \.self) { Text($0.rawValue).tag($0.rawValue) }
                    }.labelsHidden().frame(width: 210)
                    Menu("Export…") { ForEach(RebellionFormat.allCases, id: \.self) { format in Button(format.rawValue.uppercased()) { model.exportComparison(format) } } }
                }
                ForEach(comparison.notices, id: \.self) { Text($0).font(.caption).foregroundStyle(.secondary) }
                ForEach(comparison.changes.filter { changeFilter == "All changes" || $0.kind.rawValue == changeFilter }) { change in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(change.kind.rawValue + " · " + change.fieldID).font(.system(.caption, design: .monospaced)).bold()
                        Text(change.detail).font(.caption)
                        Text(change.evidence).font(.caption).foregroundStyle(.secondary)
                    }.padding(8).frame(maxWidth: .infinity, alignment: .leading).background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
                }
            }
        }
    }
    private var matrixRows: [CompatibilityRecord] {
        model.records.filter { row in
            (statusFilter == "All states" || row.status.rawValue == statusFilter) &&
            (matrixSearch.isEmpty || [row.capability, row.context.label, row.source, row.evidence].contains { $0.localizedCaseInsensitiveContains(matrixSearch) })
        }.sorted { $0.context.label + $0.capability < $1.context.label + $1.capability }
    }
    private var compatibilityPage: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                TextField("Search capability, model, build or evidence", text: $matrixSearch).textFieldStyle(.roundedBorder)
                Picker("State", selection: $statusFilter) {
                    Text("All states").tag("All states")
                    ForEach(CompatibilityStatus.allCases, id: \.self) { Text($0.rawValue).tag($0.rawValue) }
                }.labelsHidden().frame(width: 150)
                Menu("Export filtered…") {
                    ForEach(RebellionFormat.allCases, id: \.self) { format in Button(format.rawValue.uppercased()) { model.exportRecords(matrixRows, format: format) } }
                }
                Button("Import…") { model.importDocument(compatibility: true) }
            }
            Text("Verified: tested with evidence. Inferred: supported hypothesis. Failed: observed failure. Unverified: awaiting a test. Unavailable: no accessible reading in the stated scope.")
                .font(.caption).foregroundStyle(.secondary)
            ForEach(matrixRows) { record in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(record.capability).font(.system(.subheadline, design: .monospaced)).bold()
                        Spacer()
                        Text(record.status.rawValue).font(.caption.bold()).foregroundStyle(record.status == .failed ? .red : .primary)
                        Button("Edit") { model.prepareRecord(record) }
                        Button("Delete", role: .destructive) { deleteRecordID = record.id }
                    }
                    Text(record.context.label).font(.caption).foregroundStyle(.secondary)
                    Text("Source: " + record.source).font(.caption)
                    Text(record.evidence).font(.caption).textSelection(.enabled)
                }.padding(10).background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
            }
            if matrixRows.isEmpty { Text("No matching compatibility records. Add evidence for the current capture below.").foregroundStyle(.secondary).font(.caption) }
            GroupBox(model.editingRecord == nil ? "Add compatibility evidence" : "Edit compatibility evidence") {
                VStack(alignment: .leading, spacing: 9) {
                    Text(model.editingRecord?.context.label ?? model.current?.context.label ?? "Capture or import a snapshot first.")
                        .font(.caption).foregroundStyle(.secondary)
                    TextField("Capability or property", text: $model.draftCapability)
                    HStack {
                        Picker("State", selection: $model.draftStatus) {
                            ForEach(CompatibilityStatus.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }
                        TextField("Evidence source", text: $model.draftSource)
                    }
                    TextField("Observed result, test conditions and evidence", text: $model.draftEvidence, axis: .vertical).lineLimit(3...6)
                    HStack {
                        Button("Save evidence") { model.saveRecord() }.disabled(model.current == nil && model.editingRecord == nil)
                        if model.editingRecord != nil { Button("Cancel edit") { model.prepareRecord() } }
                    }
                }.textFieldStyle(.roundedBorder).padding(5)
            }
        }
    }
}
