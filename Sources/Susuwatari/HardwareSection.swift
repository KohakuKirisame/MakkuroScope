// SPDX-License-Identifier: AGPL-3.0-only

/// Display labels belong here. Snapshot JSON carries the underlying typed values.
public struct HardwareSection: Encodable, Sendable {
    public let title: String
    public let rows: [HardwareField]

    public init(_ title: String, _ rows: [HardwareField]) {
        self.title = title
        self.rows = rows
    }
}

public struct HardwareField: Codable, Equatable, Sendable {
    public let label: String
    public let value: String?

    public init(_ label: String, _ value: String?) {
        self.label = label
        self.value = value
    }
}
