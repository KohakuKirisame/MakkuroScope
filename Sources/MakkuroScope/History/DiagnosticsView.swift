// SPDX-License-Identifier: AGPL-3.0-only

import SwiftUI
import GriefSeed
import Homura

struct DiagnosticsView: View {
    @Bindable var center: FlightCenter
    let compact: Bool
    @State private var query = ""
    @State private var section = "Findings"

    var body: some View {
        VStack(spacing: 10) {
            Picker(tr("Diagnostics"), selection: $section) {
                ForEach(["Findings", "Events", "Alerts"], id: \.self) { Text(translated($0)).tag($0) }
            }.pickerStyle(.segmented).labelsHidden()
            if section != "Alerts" {
                TextField(tr("Filter by issue, protocol or port"), text: $query).textFieldStyle(.roundedBorder)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if section == "Alerts" {
                        AlertSettings(center: center, compact: compact)
                    } else if section == "Events" {
                        let events = center.events.filter { item in
                            matches([item.kind, item.title, item.detail, item.portID, item.deviceID, item.metricID])
                        }
                        Text(tr("Recent events · {0}", events.count)).font(.headline)
                        if events.isEmpty { Text(tr("No matching events in this run.")).foregroundStyle(.secondary) }
                        ForEach(events) { event in
                            EventRow(event: event)
                            Divider()
                        }
                    } else {
                        let results = center.findings.filter { item in
                            matches([item.category, item.title, item.cause, item.confidence, item.advice,
                                     item.portID, item.deviceID] + item.evidence)
                        }
                        HStack {
                            Text(tr("Recent findings · {0}", results.count)).font(.headline)
                            Spacer()
                            if !compact { ReportMenu(report: .diagnoses(results)) }
                        }
                        Text(tr("Possible causes are based on observed events. A timing match alone cannot establish cause."))
                            .font(.callout).foregroundStyle(.secondary)
                        if results.isEmpty {
                            ContentUnavailableView(tr("No matching findings"), systemImage: "waveform.path.ecg",
                                description: Text(tr("Use History to review recorded sessions. Live findings last until you quit.")))
                        }
                        ForEach(results) { item in FindingCard(item: item, events: center.events) }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
        }.padding(compact ? 14 : 20)
    }

    private func matches(_ fields: [String?]) -> Bool {
        query.isEmpty || fields.compactMap { $0 }.contains { $0.localizedCaseInsensitiveContains(query) || translated($0).localizedCaseInsensitiveContains(query) }
    }
}

struct EventRow: View {
    let event: DiagnosticEvent
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Image(systemName: event.kind == "marker" ? "bookmark.fill" : "circle.fill")
                    .font(.system(size: 8)).foregroundStyle(Palette.accent)
                Text(event.kind == "marker" ? event.title : translated(event.title)).fontWeight(.medium)
                Spacer()
                Text(localDate(event.time, date: .abbreviated, time: .standard)).font(.caption).monospacedDigit()
            }
            if !event.detail.isEmpty { Text(translated(event.detail)).font(.callout).foregroundStyle(.secondary) }
            let labels = [event.portID, event.metricID].compactMap { $0 }
            if !labels.isEmpty {
                Text(labels.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct FindingCard: View {
    let item: Diagnosis
    let events: [DiagnosticEvent]
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Label(translated(item.title), systemImage: "stethoscope").font(.headline)
                Spacer()
                Text(tr("Confidence") + " · " + translated(item.confidence)).font(.caption).foregroundStyle(.secondary)
            }
            Text([localDate(item.time, date: .abbreviated, time: .standard), item.portID].compactMap { $0 }.joined(separator: " · "))
                .font(.caption).foregroundStyle(.secondary)
            Text(tr("Possible cause")).font(.caption.bold()).foregroundStyle(.secondary)
            Text(translated(item.cause))
            Text(tr("Evidence")).font(.caption.bold()).foregroundStyle(.secondary)
            ForEach(item.evidence.indices, id: \.self) { index in
                Text("• " + translated(item.evidence[index])).font(.callout)
            }
            let related = events.filter { item.eventIDs.contains($0.id) }
            if !related.isEmpty {
                DisclosureGroup(tr("Related events ({0})", related.count)) {
                    ForEach(related) { event in EventRow(event: event).padding(.top, 6) }
                }
            }
            Divider()
            Label(translated(item.advice), systemImage: "wrench.and.screwdriver").font(.callout)
        }.textSelection(.enabled).padding(14)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12))
    }
}

private struct AlertSettings: View {
    @Bindable var center: FlightCenter
    let compact: Bool
    var body: some View {
        Toggle(tr("macOS notifications"), isOn: Binding(get: { center.rules.notificationsEnabled },
                                                      set: { center.enableAlerts($0) }))
            .toggleStyle(.switch).disabled(center.permissionPending).font(.headline)
        if let message = center.alertError { Text(translated(message)).foregroundStyle(.orange) }
        Text(tr("Thresholds affect detection. The switches control notifications only. Recording has its own switch."))
            .font(.callout).foregroundStyle(.secondary)
        GroupBox {
            VStack(alignment: .leading, spacing: 12) {
                Toggle(tr("Frequent disconnects"), isOn: $center.rules.disconnectAlertsEnabled)
                Stepper(tr("Disconnects · {0}", center.rules.disconnectThreshold), value: $center.rules.disconnectThreshold, in: 2...20)
                adjust(tr("Time window"), $center.rules.disconnectWindowSeconds, 10...3600, 10, "s")
                Divider()
                Toggle(tr("Protocol downgrades"), isOn: $center.rules.protocolAlertsEnabled)
                adjust(tr("Rate drop"), $center.rules.protocolDropPercent, 1...100, 1, "%")
                Divider()
                Toggle(tr("Power changes"), isOn: $center.rules.powerAlertsEnabled)
                adjust(tr("Power change"), $center.rules.powerChangeWatts, 1...200, 1, "W")
                adjust(tr("Relative change"), $center.rules.powerChangePercent, 1...100, 1, "%")
                adjust(tr("Voltage deviation"), $center.rules.voltageDeviationPercent, 1...50, 1, "%")
            }.padding(7)
        }
        GroupBox {
            VStack(alignment: .leading, spacing: 12) {
                Toggle(tr("Temperature anomalies"), isOn: $center.rules.temperatureAlertsEnabled)
                adjust(tr("High temperature"), $center.rules.highTemperatureCelsius, 30...120, 1, "°C")
                adjust(tr("Battery temperature"), $center.rules.batteryTemperatureCelsius, 25...80, 1, "°C")
                adjust(tr("Temperature rise"), $center.rules.temperatureRiseCelsius, 1...50, 1, "°C")
                adjust(tr("Rise window"), $center.rules.temperatureWindowSeconds, 5...600, 5, "s")
                Divider()
                adjust(tr("Repeat delay"), $center.rules.notificationCooldownSeconds, 10...3600, 10, "s")
                adjust(tr("Correlation window"), $center.rules.correlationWindowSeconds, 2...120, 1, "s")
                adjust(tr("Maximum sample gap"), $center.rules.maximumSampleGapSeconds, 3...60, 1, "s")
            }.padding(7)
        }
        Button(tr("Reset alert settings")) { center.rules = AlertRules() }
    }

    private func adjust(_ name: String, _ value: Binding<Double>, _ range: ClosedRange<Double>,
                        _ step: Double, _ unit: String) -> some View {
        Stepper(value: value, in: range, step: step) {
            HStack {
                Text(name)
                Spacer()
                Text("\(Int(value.wrappedValue)) \(unit)").monospacedDigit().foregroundStyle(.secondary)
            }
        }
    }
}
