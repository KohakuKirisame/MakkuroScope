// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI
import ScopeCore
import Sibyl
import Hikaridama
import Rebellion

struct ExplorerView: View {
    let snapshot: Snapshot
    let compact: Bool
    let sharing: InterfaceSharingModel
    @State private var showEditor = false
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
                    Label(tr("Hardware explorer"), systemImage: "point.3.connected.trianglepath.dotted").font(.headline)
                    Text(tr("Inspect hardware properties, compare system builds and manage compatibility evidence."))
                        .font(.caption).foregroundStyle(.secondary)
                    Text(tr("Use Window to open the explorer.")).font(.caption.weight(.medium))
                }.padding()
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        header
                        Picker(tr("Workspace"), selection: $page) {
                            ForEach(["Explore", "Captures & differences", "Compatibility"], id: \.self) { Text(translated($0)).tag($0) }
                        }.pickerStyle(.segmented)
                        if let message = model.message {
                            HStack(alignment: .top) {
                                Image(systemName: "info.circle")
                                Text(translated(message)).font(.caption).textSelection(.enabled)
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
                .confirmationDialog(tr("Run a single-worker CPU experiment?"), isPresented: $confirmLoad, titleVisibility: .visible) {
                    Button(tr("Start {0}-second CPU load", duration)) { model.beginExperiment(seconds: duration) }
                    Button(tr("Cancel"), role: .cancel) {}
                } message: {
                    Text(tr("This uses one CPU worker for {0} seconds, plus 3 seconds of baseline and 3 seconds of recovery. The Mac may warm up. Cancel at any time; elevated thermal pressure stops the experiment.", duration))
                }
                .confirmationDialog(tr("Delete this saved capture?"), isPresented: Binding(get: { deleteCaptureID != nil }, set: { if !$0 { deleteCaptureID = nil } })) {
                    Button(tr("Delete capture"), role: .destructive) { if let id = deleteCaptureID { model.delete(id) }; deleteCaptureID = nil }
                }
                .confirmationDialog(tr("Delete this compatibility record?"), isPresented: Binding(get: { deleteRecordID != nil }, set: { if !$0 { deleteRecordID = nil } })) {
                    Button(tr("Delete record"), role: .destructive) { if let id = deleteRecordID { model.deleteRecord(id) }; deleteRecordID = nil }
                }
            }
        }
    }
    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(tr("Hardware explorer")).font(.title2.bold())
                    Text(model.current?.context.label ?? tr("Named hardware properties and local evidence"))
                        .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                }
                Spacer()
                Button { model.refresh(snapshot) } label: {
                    Label(model.busy ? tr("Reading…") : tr("Capture this Mac"), systemImage: "arrow.clockwise")
                }.disabled(model.busy || model.experimentRunning)
            }
            if let current = model.current {
                Text(tr("{0} fields · {1} service instances · {2}", current.fields.count, current.nodes.count, localDate(current.capturedAt, date: .abbreviated, time: .standard)))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
    private var explorePage: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                TextField(tr("Search properties, meaning or source"), text: $model.search).textFieldStyle(.roundedBorder)
                Picker(tr("Service"), selection: $model.service) { ForEach(model.services, id: \.self) { Text(translated($0)).tag($0) } }.labelsHidden().frame(maxWidth: 240)
                Toggle(tr("Unknown"), isOn: $model.unknownOnly).toggleStyle(.checkbox)
            }
            HStack(alignment: .top, spacing: 16) {
                fieldBrowser.frame(minWidth: 220, maxWidth: 290)
                fieldDetail.frame(maxWidth: .infinity, alignment: .leading)
            }
            experimentSection
            DisclosureGroup(tr("Additional named property")) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(tr("Query a known property name on a permitted hardware service. Numeric members and types are retained; identifying fields are excluded."))
                        .font(.caption).foregroundStyle(.secondary)
                    HStack {
                        Picker(tr("Service"), selection: $probeService) {
                            ForEach(InterfaceExplorer.allowedServices, id: \.self) { Text(translated($0)).tag($0) }
                        }.labelsHidden().frame(maxWidth: 240)
                        TextField(tr("Property name"), text: $probeKey).textFieldStyle(.roundedBorder)
                        Button(tr("Add & capture")) {
                            let key = probeKey.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard InterfacePrivacy.safeKey(key), !key.isEmpty else { model.message = tr("Enter a nonidentifying property name."); return }
                            let probe = InterfaceProbe(service: probeService, key: key)
                            if !model.probes.contains(probe) { model.probes.append(probe) }
                            model.refresh(snapshot); probeKey = ""
                        }.disabled(model.busy || model.experimentRunning || model.probes.count >= 64)
                    }
                    ForEach(model.probes, id: \.self) { probe in
                        HStack {
                            Text(probe.service + " · " + probe.key).font(.caption)
                            Button(tr("Remove")) { model.probes.removeAll { $0 == probe } }.buttonStyle(.borderless)
                        }
                    }
                }.padding(.top, 8)
            }
            if let current = model.current {
                DisclosureGroup(tr("Capture coverage")) {
                    VStack(alignment: .leading, spacing: 5) { ForEach(current.notices, id: \.self) { Text(translated($0)).font(.caption).foregroundStyle(.secondary) } }.padding(.top, 8)
                }
            }
            saveBar
        }
    }
    private var fieldBrowser: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(tr("{0} matching fields", model.filteredFields.count)).font(.caption).foregroundStyle(.secondary)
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
                                        Text(tr("New")).font(.system(size: 9, weight: .bold)).foregroundStyle(.green)
                                    }
                                }
                                Text(translated(field.value.label) + (field.unit.map { " " + $0 } ?? "")).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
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
                Text(translated(field.value.label)).font(.system(.title3, design: .monospaced)).textSelection(.enabled)
                detailLine(tr("Type"), field.value.kind.rawValue)
                detailLine(tr("Unit"), field.unit ?? tr("Unknown"))
                detailLine(tr("Source"), field.source)
                if let node = current.nodes.first(where: { $0.id == field.nodeID }) {
                    detailLine(tr("Class"), node.registryClass)
                    detailLine(tr("Scope"), node.scope)
                    if !node.ancestry.isEmpty {
                        DisclosureGroup(tr("Class hierarchy")) {
                            Text((node.ancestry + [node.registryClass]).joined(separator: " → "))
                                .font(.caption).foregroundStyle(.secondary).textSelection(.enabled).padding(.top, 4)
                        }
                    }
                }
                Divider()
                Text(tr("Interpretation & evidence")).font(.subheadline.bold())
                if model.candidates.isEmpty {
                    Text(tr("Unknown. The available observations do not support a semantic candidate.")).font(.caption).foregroundStyle(.secondary)
                }
                ForEach(model.candidates) { candidate in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(translated(candidate.meaning) + " · " + tr("Confidence") + " · " + translated(candidate.confidence.rawValue)).font(.caption.bold())
                        Text(tr("Unit: ") + (candidate.unit ?? tr("Unknown"))).font(.caption)
                        ForEach(Array(candidate.evidence.enumerated()), id: \.offset) { _, evidence in
                            Text(translated(evidence.detail) + tr(" Source: ") + translated(evidence.source)).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                        }
                    }.padding(8).frame(maxWidth: .infinity, alignment: .leading).background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
                }
                DisclosureGroup(tr("Pair with a reference measurement")) { referenceEditor(field) }
                Button(tr("Add compatibility evidence")) { model.prepareRecord(); showEditor = true; page = "Compatibility" }
            } else {
                Text(tr("Select a property to inspect its type, scope and supporting evidence.")).foregroundStyle(.secondary)
            }
        }
    }
    private func detailLine(_ name: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(name).foregroundStyle(.secondary).frame(width: 50, alignment: .leading)
            Text(translated(value)).textSelection(.enabled)
        }.font(.caption)
    }
    private func referenceEditor(_ field: InterfaceField) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(tr("Enter a simultaneous reading from a reference instrument. The current raw value is paired with it. Calibration needs five or more varying pairs."))
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                TextField(tr("Reference value"), text: $model.referenceValue)
                TextField(tr("Unit, e.g. W"), text: $model.referenceUnit).frame(width: 110)
            }
            TextField(tr("Measured quantity"), text: $model.referenceMeaning)
            TextField(tr("Instrument or reference source"), text: $model.referenceSource)
            Button(tr("Add pair")) { model.addReference() }.disabled(field.value.numeric == nil)
            ForEach(model.current?.references.filter { $0.fieldID == field.id } ?? []) { reference in
                HStack {
                    Text("\(reference.rawValue, specifier: "%.4g") → \(reference.referenceValue, specifier: "%.4g") \(reference.unit)").font(.caption)
                    Spacer()
                    Button(tr("Remove")) { model.removeReference(reference.id) }.buttonStyle(.borderless)
                }
            }
        }.textFieldStyle(.roundedBorder).padding(.top, 8)
    }
    private var experimentSection: some View {
        GroupBox(tr("Controlled CPU response")) {
            VStack(alignment: .leading, spacing: 8) {
                Text(tr("Capture a baseline, one CPU worker and recovery. Evidence describes observed responses; exact meanings require independent reference measurements."))
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Stepper(tr("{0} seconds of load", duration), value: $duration, in: 5...30, step: 5)
                        .disabled(model.experimentRunning).frame(maxWidth: 230)
                    Spacer()
                    if model.experimentRunning {
                        if let progress = model.progress {
                            Text("\(translated(progress.phase)) · \(progress.elapsedSeconds)/\(progress.totalSeconds)s").font(.caption)
                        }
                        Button(tr("Cancel"), role: .cancel) { model.cancelExperiment() }
                    } else {
                        Button(tr("Start experiment…")) { confirmLoad = true }.disabled(model.busy)
                    }
                }
            }.padding(5)
        }
    }
    private var saveBar: some View {
        HStack {
            TextField(tr("Capture name"), text: $model.title).textFieldStyle(.roundedBorder)
            Button(tr("Save locally")) { model.save() }.disabled(model.current == nil || model.experimentRunning)
            Button(tr("Export JSON…")) { model.exportCurrent() }.disabled(model.current == nil)
        }
    }
    private var capturePage: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(tr("Saved interface captures")).font(.headline)
                Spacer()
                Button(tr("Import JSON…")) { model.importDocument() }
                Button(tr("Refresh library")) { Task { await model.readLibrary() } }
            }
            saveBar
            if model.captures.isEmpty { Text(tr("Save a capture on each Mac or system build, then import the JSON documents here.")).font(.caption).foregroundStyle(.secondary) }
            ForEach(model.captures) { capture in
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(capture.title == "Interface capture" ? tr("Interface capture") : capture.title).font(.subheadline.bold())
                        Text(translated(capture.context.label)).font(.caption).foregroundStyle(.secondary)
                        Text(tr("{0} · {1} fields", localDate(capture.capturedAt), capture.fieldCount)).font(.caption2).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(tr("Open")) { model.load(capture.id); page = "Explore" }
                    Button(tr("Delete"), role: .destructive) { deleteCaptureID = capture.id }
                }.padding(10).background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
            }
            if model.captures.count >= 2 {
                Divider()
                HStack {
                    Picker(tr("Before"), selection: $beforeID) {
                        Text(tr("Choose capture")).tag(Optional<UUID>.none)
                        ForEach(model.captures) { Text($0.title + " · " + ($0.context.build ?? $0.context.osVersion)).tag(Optional($0.id)) }
                    }
                    Picker(tr("After"), selection: $afterID) {
                        Text(tr("Choose capture")).tag(Optional<UUID>.none)
                        ForEach(model.captures) { Text($0.title + " · " + ($0.context.build ?? $0.context.osVersion)).tag(Optional($0.id)) }
                    }
                    Button(tr("Compare")) { if let beforeID, let afterID { model.compare(beforeID, afterID) } }
                        .disabled(beforeID == nil || afterID == nil || beforeID == afterID)
                }
            }
            if let comparison = model.comparison {
                HStack {
                    Text(tr("{0} interface changes", comparison.changes.count)).font(.headline)
                    Spacer()
                    Picker(tr("Filter"), selection: $changeFilter) {
                        Text(tr("All changes")).tag("All changes")
                        ForEach(InterfaceChangeKind.allCases, id: \.self) { Text(translated($0.rawValue)).tag($0.rawValue) }
                    }.labelsHidden().frame(width: 210)
                    Menu(tr("Export…")) { ForEach(RebellionFormat.allCases, id: \.self) { format in Button((format == .text ? tr("Text report") : format.rawValue.uppercased())) { model.exportComparison(format) } } }
                }
                ForEach(comparison.notices, id: \.self) { Text(translated($0)).font(.caption).foregroundStyle(.secondary) }
                ForEach(comparison.changes.filter { changeFilter == "All changes" || $0.kind.rawValue == changeFilter }) { change in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(translated(change.kind.rawValue) + " · " + change.fieldID).font(.system(.caption, design: .monospaced)).bold()
                        Text(translated(change.detail)).font(.caption)
                        Text(translated(change.evidence)).font(.caption).foregroundStyle(.secondary)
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
            CompatibilitySharingView(model: sharing, compact: compact)
            Text(tr("Local evidence")).font(.headline)
            HStack {
                TextField(tr("Search capability, model, build or evidence"), text: $matrixSearch).textFieldStyle(.roundedBorder)
                Picker(tr("State"), selection: $statusFilter) {
                    Text(tr("All states")).tag("All states")
                    ForEach(CompatibilityStatus.allCases, id: \.self) { Text(translated($0.rawValue)).tag($0.rawValue) }
                }.labelsHidden().frame(width: 150)
                Menu(tr("Export filtered…")) {
                    ForEach(RebellionFormat.allCases, id: \.self) { format in Button((format == .text ? tr("Text report") : format.rawValue.uppercased())) { model.exportRecords(matrixRows, format: format) } }
                }
                Button(tr("Import…")) { model.importDocument(compatibility: true) }
            }
            Text(tr("Verified: tested with evidence. Inferred: supported hypothesis. Failed: observed failure. Unverified: awaiting a test. Unavailable: no accessible reading in the stated scope."))
                .font(.caption).foregroundStyle(.secondary)
            ForEach(matrixRows) { record in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(record.capability).font(.system(.subheadline, design: .monospaced)).bold()
                        Spacer()
                        Text(translated(record.status.rawValue)).font(.caption.bold()).foregroundStyle(record.status == .failed ? .red : .primary)
                        Button(tr("Edit")) { model.prepareRecord(record); showEditor = true }
                        Button(tr("Delete"), role: .destructive) { deleteRecordID = record.id }
                    }
                    Text(translated(record.context.label)).font(.caption).foregroundStyle(.secondary)
                    Text(tr("Source: ") + record.source).font(.caption)
                    Text(record.evidence).font(.caption).textSelection(.enabled)
                }.padding(10).background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
            }
            if matrixRows.isEmpty { Text(tr("No matching compatibility records. Add evidence for the current capture below.")).foregroundStyle(.secondary).font(.caption) }
            DisclosureGroup(model.editingRecord == nil ? tr("Add compatibility evidence") : tr("Edit compatibility evidence"), isExpanded: $showEditor) {
                VStack(alignment: .leading, spacing: 9) {
                    Text(model.editingRecord?.context.label ?? model.current?.context.label ?? tr("Capture or import a snapshot first."))
                        .font(.caption).foregroundStyle(.secondary)
                    TextField(tr("Capability or property"), text: $model.draftCapability)
                    HStack {
                        Picker(tr("State"), selection: $model.draftStatus) {
                            ForEach(CompatibilityStatus.allCases, id: \.self) { Text(translated($0.rawValue)).tag($0) }
                        }
                        TextField(tr("Evidence source"), text: $model.draftSource)
                    }
                    TextField(tr("Observed result, test conditions and evidence"), text: $model.draftEvidence, axis: .vertical).lineLimit(3...6)
                    HStack {
                        Button(tr("Save evidence")) { model.saveRecord() }.disabled(model.current == nil && model.editingRecord == nil)
                        if model.editingRecord != nil { Button(tr("Cancel edit")) { model.prepareRecord() } }
                    }
                }.textFieldStyle(.roundedBorder).padding(5)
            }
        }
    }
}
