// SPDX-License-Identifier: AGPL-3.0-only

import Foundation

public struct SensorReading: Encodable, Sendable, Identifiable {
    public enum Kind: String, Encodable, Sendable, CaseIterable {
        case temperature, voltage, power, fan

        public var unit: String {
            switch self {
            case .temperature: "°C"
            case .voltage: "V"
            case .power: "W"
            case .fan: "RPM"
            }
        }
    }

    public let key: String
    public let name: String
    public let kind: Kind
    public let value: Double?
    public let unit: String
    public let inferred: Bool
    public var id: String { "smc." + key }
    public let source = "AppleSMC"

    init(key: String, kind: Kind, value: Double?) {
        self.key = key
        self.kind = kind
        self.value = value
        unit = kind.unit
        let label = Self.labels[key]
        inferred = label == nil && kind != .fan
        if let label {
            name = label
        } else if kind == .fan, let number = Int(key.dropFirst().prefix(1), radix: 16) {
            name = "Fan \(number + 1)"
        } else if key.hasPrefix("Tg") {
            name = "GPU family"
        } else if key.hasPrefix("Tp") || key.hasPrefix("Te") {
            name = "CPU family"
        } else {
            name = "SMC \(kind.rawValue)"
        }
    }

    private static let labels: [String: String] = [
        "TB0T": "Battery", "VD0R": "DC input", "PDTR": "DC input",
        "PSTR": "System power", "PPBR": "Battery rail"
    ]

    // Only numeric measurement families. Never read fan controls, limits or target speeds.
    static func classify(_ key: String) -> Kind? {
        guard key.utf8.count == 4, key.utf8.allSatisfy({ (48...57).contains($0) ||
            (65...90).contains($0) || (97...122).contains($0) }) else { return nil }
        switch key.first {
        case "T": return .temperature
        case "V": return .voltage
        case "P": return .power
        case "F" where key.hasSuffix("Ac") && key.dropFirst().first?.isHexDigit == true: return .fan
        default: return nil
        }
    }
}

extension SMCValue {
    /// Decode the reported type. A zero RPM stopped fan is a valid observation.
    func measurement(_ kind: SensorReading.Kind) -> Double? {
        let value: Double
        switch (type, kind) {
        case (0x666c7420, _): // flt
            guard let float else { return nil }
            value = float
        case (0x66706532, .fan): // fpe2
            guard bytes.count == 2, let unsigned else { return nil }
            value = Double(unsigned) / 4
        case (0x73703738, .temperature): // sp78
            guard bytes.count == 2 else { return nil }
            value = Double(Int8(bitPattern: bytes[0])) + Double(bytes[1]) / 256
        default: return nil
        }
        let range: ClosedRange<Double>
        switch kind {
        case .fan: range = 0...40_000
        case .temperature: range = -50...150
        case .voltage: range = -60...60
        case .power: range = -2_000...2_000
        }
        return range.contains(value) ? value : nil
    }
}

/// Owned by the sampling actor. Each wake starts a new SMC connection and sensor inventory.
public final class SensorSampler {
    private let smc: EnergySMC?
    private lazy var channels: [(String, SensorReading.Kind)]? = smc?.keyNames()?.compactMap { key in
        guard let kind = SensorReading.classify(key),
              let data = smc?.read(key), data.measurement(kind) != nil else { return nil }
        return (key, kind)
    }

    public init() { smc = EnergySMC() }

    /// The closed menu bar needs only sensors the user has pinned. Keep their history
    /// without loading the complete sensor inventory on a background-only launch.
    public func sample(keys: Set<String>? = nil) -> (power: Power?, sensors: [SensorReading]?) {
        let selection: [(String, SensorReading.Kind)]?
        if let keys {
            selection = smc == nil ? nil : keys.sorted().compactMap { key in
                SensorReading.classify(key).map { (key, $0) }
            }
        } else {
            selection = channels
        }
        let readings = selection?.map { key, kind in
            SensorReading(key: key, kind: kind, value: smc?.read(key)?.measurement(kind))
        }
        return (Power.capture(smc: smc), readings)
    }
}
