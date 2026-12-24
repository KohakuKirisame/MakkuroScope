// SPDX-License-Identifier: AGPL-3.0-only

import SwiftUI
import ScopeCore
import Kotodama

/// Observation records the dependency in this view's body. A sample does not
/// invalidate the containing page, its form controls, navigation or menus.
struct LiveSnapshot<Content: View>: View {
    let monitor: Monitor
    @ViewBuilder let content: (Snapshot) -> Content

    var body: some View {
        if let snapshot = monitor.snapshot { content(snapshot) }
    }
}

struct LiveMetricText: View {
    let monitor: Monitor
    let id: String

    var body: some View {
        Text(verbatim: monitor.metricValues[id]?.text ?? "—").monospacedDigit()
    }
}

struct SampleTimestamp: View {
    let monitor: Monitor
    let compact: Bool
    var body: some View {
        LiveSnapshot(monitor: monitor) { snapshot in
            HStack(spacing: 6) {
                if monitor.flight.active != nil {
                    Label("REC", systemImage: "record.circle").foregroundStyle(.red)
                } else { Circle().fill(Palette.accent).frame(width: 6, height: 6) }
                if !compact || monitor.flight.active == nil {
                    Text(localDate(snapshot.capturedAt, date: .omitted, time: compact ? .shortened : .standard))
                }
            }.monospacedDigit().foregroundStyle(.secondary).font(.caption)
        }
    }
}

struct CompanionStatus<Content: View>: View {
    let monitor: Monitor
    @ViewBuilder let content: (CompanionMood) -> Content
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let sample = monitor.snapshot
        let visible = monitor.inspectorVisible
        let mood = CompanionMood.resolve(
            thermal: sample?.thermalState,
            testing: DriveTestModel.shared.running,
            recording: monitor.flight.active != nil,
            charging: sample?.power?.isCharging,
            battery: sample?.power?.batteryPercent,
            cpu: sample?.silicon.groups.first { $0.id == "cpu" }?.utilizationPercent,
            inspecting: visible && [.explorer, .devices, .ports, .cables, .cards, .sensors, .displays].contains(monitor.page),
            diagnostic: visible && [.diagnostics, .share].contains(monitor.page),
            active: visible && (monitor.appActive || NSApp.activationPolicy() == .accessory),
            dark: scheme == .dark,
            experimenting: ExplorerModel.shared.experimentRunning
        )
        content(mood)
    }
}
