// SPDX-License-Identifier: AGPL-3.0-only

import SwiftUI
import Charts
import Homura
import GriefSeed

struct HistoryView: View {
    @Bindable var center: FlightCenter
    let compact: Bool
    @State private var browser = SessionBrowser()
    @State private var deleting: RecordingSession?
    @State private var marker = ""
    @State private var selectedID: UUID?
    @State private var tab = "Events"
    @State private var search = ""

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                controls
                if let error = center.error { Text(translated(error)).foregroundStyle(.orange).textSelection(.enabled) }
                if center.sessions.isEmpty {
                    ContentUnavailableView(tr("No saved sessions"), systemImage: "clock",
                        description: Text(tr("Start a local recording to review changes after you quit or restart.")))
                } else {
                    sessionPicker
                    if let raw = browser.raw, raw.session.id == selectedID {
                        if !compact { filters(raw.session) }
                        if let slice = browser.filtered {
                            if browser.loading { ProgressView().controlSize(.small) }
                            ReplayChart(browser: browser, center: center, compact: compact)
                            markerEditor(slice)
                            timeline(slice)
                            pagination
                        }
                    }
                }
            }.padding(compact ? 14 : 20)
        }
        .task {
            await center.reload()
            if let initial = center.sessions.first, selectedID == nil { selectedID = initial.id }
        }
        .onChange(of: selectedID) { _, id in
            if let session = center.sessions.first(where: { $0.id == id }) {
                Task { await browser.choose(session, center: center) }
            } else { browser.clear() }
        }
        .onChange(of: center.sessions.map(\.id)) { _, ids in
            if !ids.contains(where: { $0 == selectedID }) { selectedID = ids.first }
        }
        .onChange(of: center.active?.id) { _, newID in
            if let newID { selectedID = newID }
            else if let id = selectedID { Task { await browser.load(id, center: center, samePage: true) } }
        }
        .task(id: browser.playing) {
            if browser.playing { await browser.play(center: center) }
        }
        .onDisappear { browser.playing = false }
        .confirmationDialog(tr("Delete this session and its history?"), isPresented: Binding(
            get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { item in
                Button(tr("Delete ") + item.name, role: .destructive) { Task { await center.remove(item.id) } }
            }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Label(tr("Flight Recorder"), systemImage: "record.circle").font(.headline)
                Spacer()
                if center.busy { ProgressView().controlSize(.small) }
                if center.active != nil {
                    Button(tr("Stop recording"), role: .destructive) { center.stop() }.disabled(center.busy)
                }
            }
            if let active = center.active {
                RecordingCount(center: center, name: active.name) {
                    if selectedID == active.id {
                        Task { await browser.load(active.id, center: center, samePage: true) }
                    }
                }
                Text(tr("Recording until you stop or quit. Refresh the session to include new samples."))
                    .foregroundStyle(.secondary).font(.caption)
            } else {
                HStack {
                    TextField(tr("Session name (optional)"), text: $center.sessionName)
                    Button(tr("Start recording")) { center.start() }.buttonStyle(.borderedProminent)
                }.disabled(center.busy)
                Text(tr("Stores performance, power, port states, USB device names and routes, events and findings on this Mac. Process lists are excluded."))
                    .foregroundStyle(.secondary).font(.caption)
            }
        }.padding(14).background(Palette.surface, in: RoundedRectangle(cornerRadius: 12))
    }

    @ViewBuilder private var sessionPicker: some View {
        HStack {
            Picker(tr("Session"), selection: $selectedID) {
                ForEach(center.sessions) { session in
                    Text(session.name + " · " + localDate(session.startedAt, date: .abbreviated, time: .shortened))
                        .tag(Optional(session.id))
                }
            }.labelsHidden().frame(maxWidth: .infinity, alignment: .leading)
            Button {
                Task {
                    await center.reload()
                    if let id = selectedID { await browser.load(id, center: center, samePage: true) }
                }
            } label: { Image(systemName: "arrow.clockwise") }.help(tr("Refresh session"))
            if let session = center.sessions.first(where: { $0.id == selectedID }) {
                if !compact, let database = try? center.store() {
                    ReportMenu(report: .session(session.id, database, browser.selection))
                        .help(tr("Export the selected filters across all pages"))
                }
                Button(role: .destructive) { deleting = session } label: { Image(systemName: "trash") }
                    .disabled(center.active?.id == session.id || center.busy).help(tr("Delete session"))
            }
        }
        if let session = browser.raw?.session {
            Text(description(session)).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func description(_ session: RecordingSession) -> String {
        let state = session.endedAt != nil ? tr("Ended") : center.active?.id == session.id ? tr("Recording") : tr("No recorded end")
        return state + tr(" · {0} samples · Page {1}", session.frameCount, browser.pageNumber)
    }

    private func filters(_ session: RecordingSession) -> some View {
        @Bindable var model = browser
        return VStack(alignment: .leading, spacing: 9) {
            HStack {
                Picker(tr("Port"), selection: $model.port) {
                    Text(tr("All ports")).tag(String?.none)
                    ForEach(browser.portOptions, id: \.self) { Text($0).tag(Optional($0)) }
                }.onChange(of: browser.port) { browser.apply() }
                Picker(tr("Device"), selection: $model.device) {
                    Text(tr("All devices")).tag(String?.none)
                    ForEach(browser.deviceOptions.keys.sorted(), id: \.self) { key in
                        Text(browser.deviceOptions[key] ?? key).tag(Optional(key))
                    }
                }.onChange(of: browser.device) { browser.apply() }
                Picker(tr("Metric"), selection: $model.metric) {
                    Text(tr("All metrics")).tag(String?.none)
                    ForEach(browser.metricOptions.keys.sorted(), id: \.self) { key in
                        Text(translated(browser.metricOptions[key] ?? key)).tag(Optional(key))
                    }
                }.onChange(of: browser.metric) { browser.apply() }
            }
            HStack {
                Toggle(tr("Time range"), isOn: $model.ranged).fixedSize()
                if browser.ranged {
                    Text(tr("From"))
                    RecordingDatePicker(value: $model.from).fixedSize().accessibilityLabel(tr("From"))
                    Text(tr("Through"))
                    RecordingDatePicker(value: $model.through).fixedSize().accessibilityLabel(tr("Through"))
                }
                Spacer()
                Button(tr("Apply")) { Task { await browser.load(session.id, center: center) } }
                Button(tr("Reset")) { Task { await browser.choose(session, center: center) } }
            }.controlSize(.small)
        }
    }

    @ViewBuilder private func markerEditor(_ slice: RecordingSlice) -> some View {
        let active = center.active?.id == slice.session.id
        if active || browser.selectedFrame != nil {
            HStack {
                TextField(tr("Marker name"), text: $marker)
                Button(active ? tr("Mark now") : tr("Mark playhead")) {
                    let date = active ? Date.now : browser.selectedFrame?.time
                    guard let date else { return }
                    let name = marker
                    Task {
                        await center.mark(slice.session.id, text: name, time: date)
                        if center.error == nil {
                            marker = ""
                            await browser.load(slice.session.id, center: center, samePage: true)
                            browser.seek(date)
                        }
                    }
                }.disabled(marker.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    @ViewBuilder private func timeline(_ slice: RecordingSlice) -> some View {
        Picker(tr("Timeline"), selection: $tab) {
            ForEach(["Events", "Findings", "Sample"], id: \.self) { Text(translated($0)).tag($0) }
        }.pickerStyle(.segmented).labelsHidden()
        if tab == "Events" {
            TextField(tr("Search events and markers"), text: $search).textFieldStyle(.roundedBorder)
            if let item = browser.event { EventComparison(event: item, browser: browser) }
            let events = slice.events.filter { item in
                search.isEmpty || [item.title, item.detail, item.kind].contains { $0.localizedCaseInsensitiveContains(search) || translated($0).localizedCaseInsensitiveContains(search) }
            }
            if events.isEmpty { Text(tr("No matching events on this page.")).foregroundStyle(.secondary) }
            ForEach(events.reversed()) { item in
                Button {
                    Task { await browser.inspect(item, center: center) }
                } label: {
                    EventRow(event: item).contentShape(Rectangle())
                }.buttonStyle(.plain).help(tr("Compare observations before and after this event"))
                Divider()
            }
        } else if tab == "Findings" {
            if !compact, let database = try? center.store() {
                ReportMenu(report: .recordedFindings(slice.session.id, database, browser.selection))
                    .help(tr("Export matching findings across all pages"))
            }
            if slice.diagnoses.isEmpty { Text(tr("No matching findings on this page.")).foregroundStyle(.secondary) }
            ForEach(slice.diagnoses.reversed()) { item in FindingCard(item: item, events: slice.events) }
        } else if let frame = browser.selectedFrame {
            let state = frame.state()
            ForEach(state.keys.sorted(), id: \.self) { name in
                HStack {
                    Text(translated(name)).foregroundStyle(.secondary)
                    Spacer()
                    Text(translated(state[name] ?? "—")).monospacedDigit().textSelection(.enabled)
                }
                Divider()
            }
        } else { Text(tr("No matching samples on this page.")).foregroundStyle(.secondary) }
    }

    @ViewBuilder private var pagination: some View {
        if let id = selectedID, browser.pageNumber > 1 || browser.next != nil {
            HStack {
                Button(tr("Previous")) { Task { await browser.load(id, center: center, direction: -1) } }
                    .disabled(browser.pageNumber == 1)
                Spacer()
                Text(tr("Page {0}", browser.pageNumber))
                Spacer()
                Button(tr("Next")) { Task { await browser.load(id, center: center, direction: 1) } }
                    .disabled(browser.next == nil)
            }.disabled(browser.loading)
        }
    }
}

private struct EventComparison: View {
    let event: DiagnosticEvent
    let browser: SessionBrowser
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(tr("Before and after · ") + (event.kind == "marker" ? event.title : translated(event.title))).font(.headline)
            if let left = browser.before, let right = browser.after {
                Text(localDate(left.time, date: .abbreviated, time: .standard) + " → " +
                     localDate(right.time, date: .abbreviated, time: .standard)).font(.caption).foregroundStyle(.secondary)
                let changes = FrameChange.between(left, right)
                if changes.isEmpty { Text(tr("No recorded differences.")) }
                ForEach(changes) { change in
                    HStack {
                        Text(translated(change.name)).lineLimit(2)
                        Spacer()
                        Text(translated(change.before ?? "—") + " → " + translated(change.after ?? "—"))
                            .multilineTextAlignment(.trailing).monospacedDigit()
                    }.font(.callout)
                }
            } else { Text(tr("A sample on each side within 60 seconds is required.")).font(.callout) }
        }.padding(12).background(Palette.surface, in: RoundedRectangle(cornerRadius: 12))
    }
}

private struct ReplayChart: View {
    @Bindable var browser: SessionBrowser
    let center: FlightCenter
    let compact: Bool

    var body: some View {
        if let frame = browser.selectedFrame, let frames = browser.filtered?.frames {
            VStack(alignment: .leading, spacing: 10) {
                let item = frame.readings.first { $0.id == browser.series }
                HStack {
                    Text(translated(item?.name ?? browser.series ?? tr("Sample"))).font(.headline)
                    Spacer()
                    Text(item?.display ?? tr("Unavailable")).monospacedDigit()
                }
                Chart {
                    ForEach(browser.points) { point in
                        LineMark(x: .value(tr("Time"), point.time), y: .value(tr("Reading"), point.value),
                                 series: .value(tr("Segment"), point.segment)).foregroundStyle(Palette.accent)
                        if browser.points.count == 1 {
                            PointMark(x: .value(tr("Time"), point.time), y: .value(tr("Reading"), point.value))
                        }
                    }
                    RuleMark(x: .value(tr("Playhead"), frame.time)).foregroundStyle(Color.secondary)
                    if let item {
                        PointMark(x: .value(tr("Playhead"), frame.time), y: .value(tr("Reading"), item.value)).foregroundStyle(Palette.accent)
                    }
                }
                .chartXSelection(value: Binding<Date?>(get: { frame.time }, set: { date in
                    if let date { browser.seek(date) }
                }))
                .frame(height: compact ? 105 : 170)
                HStack {
                    Button {
                        if !browser.playing && browser.position == frames.count - 1 && browser.next == nil {
                            browser.position = 0
                        }
                        browser.playing.toggle()
                    } label: { Image(systemName: browser.playing ? "pause.fill" : "play.fill") }
                        .help(browser.playing ? tr("Pause") : tr("Play"))
                    if frames.count > 1 {
                        Slider(value: Binding(get: { Double(browser.position) }, set: { browser.playing = false; browser.position = Int($0) }),
                               in: 0...Double(frames.count - 1), step: 1).accessibilityLabel(tr("Playhead"))
                    }
                    Text(localDate(frame.time, date: compact ? .omitted : .abbreviated, time: .standard))
                        .font(.caption).monospacedDigit()
                    PlaybackSpeed(browser: browser)
                }
                Text(tr("{0} / {1} samples · ", browser.position + 1, frames.count) + (frame.powerSource.map { translated($0) } ?? tr("Power unknown")) +
                     " · " + (frame.thermalState.map { translated($0) } ?? tr("Thermal state unknown")))
                    .font(.caption).foregroundStyle(.secondary)
            }
        } else { Text(tr("No matching samples on this page.")).foregroundStyle(.secondary) }
    }
}

private struct RecordingCount: View {
    let center: FlightCenter
    let name: String
    let firstFrame: () -> Void

    var body: some View {
        Label(tr("{0} · {1} samples", name, center.written), systemImage: "circle.fill")
            .foregroundStyle(.red).lineLimit(2)
            .onChange(of: center.written) { _, count in
                if count == 1 { firstFrame() }
            }
    }
}

private struct PlaybackSpeed: View {
    @Bindable var browser: SessionBrowser

    var body: some View {
        Picker(tr("Speed"), selection: $browser.speed) {
            ForEach([1, 4, 16], id: \.self) { Text("\($0)×").tag(Double($0)) }
        }.labelsHidden().fixedSize()
    }
}

/// SwiftUI's macOS date picker cannot edit seconds.
struct RecordingDatePicker: NSViewRepresentable {
    @Binding var value: Date

    func makeCoordinator() -> Coordinator { Coordinator(value: $value) }

    func makeNSView(context: Context) -> NSDatePicker {
        let picker = NSDatePicker()
        picker.locale = Presentation.shared.language.locale
        picker.datePickerStyle = .textFieldAndStepper
        picker.datePickerElements = [.yearMonthDay, .hourMinuteSecond]
        picker.controlSize = .small
        picker.dateValue = value
        picker.target = context.coordinator
        picker.action = #selector(Coordinator.update(_:))
        return picker
    }

    func updateNSView(_ picker: NSDatePicker, context: Context) {
        context.coordinator.value = $value
        picker.locale = Presentation.shared.language.locale
        if picker.dateValue != value { picker.dateValue = value }
    }

    @MainActor final class Coordinator: NSObject {
        var value: Binding<Date>
        init(value: Binding<Date>) { self.value = value }
        @objc func update(_ picker: NSDatePicker) { value.wrappedValue = picker.dateValue }
    }
}
