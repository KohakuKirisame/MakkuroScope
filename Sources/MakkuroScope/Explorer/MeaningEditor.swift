// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI
import Sibyl

extension FieldMeaning.Quantity {
    @MainActor var name: String {
        switch self {
        case .temperature: tr("Temperature")
        case .power: tr("Power")
        case .voltage: tr("Voltage")
        case .electricCurrent: tr("Amperage")
        case .energy: tr("Energy")
        case .frequency: tr("Frequency")
        case .utilization: tr("Utilization")
        case .memoryUse: tr("Memory use")
        case .counter: tr("Counter")
        case .bytes: tr("Byte count")
        case .duration: tr("Duration")
        case .status: tr("Status")
        case .custom: tr("Custom meaning")
        }
    }
}

extension FieldMeaning {
    @MainActor var displayName: String {
        (customName ?? quantity.name) + (unit.map { " · " + $0 } ?? "")
    }
}

struct MeaningDraft: Identifiable {
    let schema: FieldSchema
    let existing: Bool
    var quantity: FieldMeaning.Quantity
    var custom: String
    var unit: String
    var id: FieldSchema { schema }

    @MainActor init(schema: FieldSchema, label: FieldMeaning?, candidate: SemanticCandidate? = nil) {
        self.schema = schema; existing = label != nil
        if let candidate {
            quantity = .custom
            // Reference units belong to the fitted measurement, not necessarily the raw reading.
            let fitted = candidate.evidence.contains { $0.kind == .referenceMeasurement }
            custom = fitted ? candidate.meaning : translated(candidate.meaning)
            unit = fitted ? "" : (candidate.unit ?? "")
        } else {
            quantity = label?.quantity ?? .custom
            custom = label?.customName ?? ""
            unit = label?.unit ?? ""
        }
    }
}

struct MeaningEditor: View {
    let model: ExplorerModel
    @State var draft: MeaningDraft
    var closeInline: (() -> Void)? = nil
    @State private var errorText: String?
    @State private var saving = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(tr("Assign meaning")).font(.headline)
            Text(draft.schema.service + " · " + draft.schema.key)
                .font(.system(.subheadline, design: .monospaced)).textSelection(.enabled)
            Picker(tr("Meaning"), selection: $draft.quantity) {
                ForEach(FieldMeaning.Quantity.allCases, id: \.self) { item in
                    Text(item.name).tag(item)
                }
            }
            if draft.quantity == .custom {
                TextField(tr("Custom meaning"), text: $draft.custom)
            }
            TextField(tr("Unit (optional)"), text: $draft.unit)
            Text(tr("This label applies to matching fields on the same Mac model, chip and macOS build. It stays local and does not change readings or verify a unit."))
                .font(.caption).foregroundStyle(.secondary)
            if let errorText { Text(translated(errorText)).font(.caption).foregroundStyle(.red) }
            HStack {
                if draft.existing {
                    Button(tr("Clear label"), role: .destructive) { save(clear: true) }
                }
                Spacer()
                Button(tr("Cancel")) { close() }.keyboardShortcut(.cancelAction)
                Button(tr("Save locally")) { save(clear: false) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(draft.quantity == .custom && draft.custom.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .textFieldStyle(.roundedBorder).padding(closeInline == nil ? 20 : 2)
        .frame(width: closeInline == nil ? 440 : nil).disabled(saving)
    }

    private func close() {
        if let closeInline { closeInline() } else { dismiss() }
    }

    private func save(clear: Bool) {
        saving = true
        Task {
            defer { saving = false }
            do {
                let value = clear ? nil : try FieldMeaning(quantity: draft.quantity, customName: draft.custom, unit: draft.unit)
                try await model.setMeaning(value, for: draft.schema)
                close()
            } catch { errorText = error.localizedDescription }
        }
    }
}

struct MeaningSummary: View {
    let label: FieldMeaning?
    let edit: () -> Void
    var body: some View {
        HStack {
            if let label {
                Label(tr("My label · {0}", label.displayName), systemImage: MeaningFilter.labeled.symbol)
                    .foregroundStyle(Palette.accent)
            } else {
                Label(tr("Unknown meaning"), systemImage: MeaningFilter.unknown.symbol)
                    .foregroundStyle(MeaningFilter.unknown.color)
            }
            Spacer()
            Button(label == nil ? tr("Assign meaning") : tr("Edit"), action: edit).controlSize(.small)
        }.font(.caption.bold())
    }
}

struct MissingPropertyDetail: View {
    let property: MissingProperty

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(property.id.key).font(.headline)
            Label(tr("Not found"), systemImage: MeaningFilter.missing.symbol)
                .foregroundStyle(MeaningFilter.missing.color).font(.subheadline.bold())
            Text(property.id.service).font(.system(.caption, design: .monospaced))
            Text(property.servicePresent
                 ? tr("No instance of this service returned the property in this capture.")
                 : tr("No matching service was found in this capture. Its properties could not be read."))
                .font(.callout)
            Divider()
            Text(tr("Interpretation & evidence")).font(.subheadline.bold())
            Text(translated(property.meaning)).font(.callout)
            Text(tr("Unit: ") + (property.unit ?? tr("Unknown"))).font(.caption)
            Text(translated(property.evidence)).font(.caption).foregroundStyle(.secondary)
            Text(tr("Availability can change with connected devices, drivers and macOS versions."))
                .font(.caption).foregroundStyle(.secondary)
        }.textSelection(.enabled)
    }
}
