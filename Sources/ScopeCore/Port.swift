// SPDX-License-Identifier: AGPL-3.0-only

import Foundation

/// IOAccessoryManager and its keys are undocumented. Only publish records
/// that identify a built-in port. USB-C and MagSafe can share a number.
public struct Port: Encodable, Identifiable, Sendable {
    public enum Kind: String, Encodable, Sendable {
        case usbC = "USB-C"
        case magSafe = "MagSafe"
    }

    public let kind: Kind
    public let number: Int
    public let connected: Bool?
    public let activeTransports: [String]?
    public let connectionCount: UInt64?
    public let overcurrentCount: UInt64?

    public var id: String { "\(kind.rawValue) \(number)" }

    static func capture() -> [Self]? {
        let rows: [Self]? = RegistryEntry.collect("IOAccessoryManager") { entry in
            guard entry.property("BuiltIn") as? Bool == true,
                  let type = entry.property("PortTypeDescription") as? String,
                  let number: Int = entry.integer("PortNumber"), number > 0 else { return nil }
            let kind: Kind
            switch type {
            case "USB-C": kind = .usbC
            case "MagSafe", "MagSafe 3": kind = .magSafe
            default: return nil
            }

            return Self(
                kind: kind, number: number,
                connected: entry.property("ConnectionActive") as? Bool,
                activeTransports: entry.property("TransportsActive") as? [String],
                connectionCount: entry.integer("ConnectionCount"),
                overcurrentCount: entry.integer("Overcurrent Count")
            )
        }
        guard let rows, !rows.isEmpty else { return nil }

        // Ambiguous identities cannot safely be attributed to one connector.
        let unique = Dictionary(grouping: rows, by: \.id).values
            .compactMap { $0.count == 1 ? $0.first : nil }
        guard !unique.isEmpty else { return nil }
        return unique.sorted {
            $0.kind == $1.kind ? $0.number < $1.number : $0.kind == .usbC
        }
    }
}

extension Port {
    public var statusLabel: String {
        connected.map { $0 ? "Connected" : "Disconnected" } ?? "Unknown"
    }

    public var transportLabel: String {
        guard let activeTransports else { return "Unavailable" }
        return activeTransports.isEmpty ? "None active" : activeTransports.joined(separator: ", ")
    }
}
