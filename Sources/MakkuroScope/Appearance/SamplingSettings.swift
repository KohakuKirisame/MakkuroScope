// SPDX-License-Identifier: AGPL-3.0-only

import SwiftUI
import Susuwatari

struct SamplingSettings: View {
    let monitor: Monitor
    @Environment(\.locale) private var locale
    @FocusState private var editing: Bool
    @State private var draft = ""
    @State private var invalid = false

    private var format: FloatingPointFormatStyle<Double> {
        .number.precision(.fractionLength(0...1)).grouping(.never).locale(locale)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label(tr("Sampling interval"), systemImage: "timer").font(.headline)
                Spacer()
                Button(tr("Reset")) { apply(SamplingInterval.standard) }
                    .controlSize(.small)
            }
            HStack(spacing: 8) {
                TextField(tr("Sampling interval"), text: $draft)
                    .focused($editing)
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .monospacedDigit()
                    .frame(width: 72)
                    .onSubmit { commit() }
                    .onChange(of: editing) { _, focused in if !focused { commit() } }
                Text(tr("seconds"))
                Stepper(tr("Sampling interval"), value: Binding(
                    get: { monitor.sampleInterval }, set: apply
                ), in: SamplingInterval.range, step: 0.1)
                .labelsHidden()
                Spacer()
                Menu(tr("Presets")) {
                    ForEach([0.5, 1, 2, 5, 10, 15, 30, 60], id: \.self) { value in
                        Button(value.formatted(format) + " s") { apply(value) }
                    }
                }
                .fixedSize()
            }
            if invalid {
                Text(tr("Enter a value from {0} to 60 seconds.", 0.5.formatted(format)))
                    .foregroundStyle(.orange).font(.callout)
            }
            Text(tr("From {0} to 60 seconds, in {1} second steps. Manual refresh and hardware changes update immediately.",
                    0.5.formatted(format), 0.1.formatted(format)))
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Text(tr("Short intervals use more power. Long intervals can miss brief changes."))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .onAppear { draft = monitor.sampleInterval.formatted(format) }
        .onChange(of: locale) { _, _ in
            draft = monitor.sampleInterval.formatted(format)
            invalid = false
        }
    }

    private func commit() {
        guard let seconds = SamplingInterval.parse(draft, locale: locale) else {
            invalid = true
            return
        }
        apply(seconds)
    }

    private func apply(_ value: Double) {
        guard let seconds = SamplingInterval.validated(value) else { return }
        invalid = false
        draft = seconds.formatted(format)
        monitor.setSampleInterval(seconds)
    }
}
