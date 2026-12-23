// SPDX-License-Identifier: AGPL-3.0-only

import Foundation

public struct DiagnosticEvent: Codable, Sendable, Identifiable {
    public let id: UUID
    public let time: Date
    public let kind: String
    public let title: String
    public let detail: String
    public let portID: String?
    public let deviceID: String?
    public let metricID: String?

    public init(id: UUID = UUID(), time: Date, kind: String, title: String, detail: String,
                portID: String? = nil, deviceID: String? = nil, metricID: String? = nil) {
        self.id = id; self.time = time; self.kind = kind; self.title = title; self.detail = detail
        self.portID = portID; self.deviceID = deviceID; self.metricID = metricID
    }
}

public struct Diagnosis: Codable, Sendable, Identifiable {
    public let id: UUID
    public let time: Date
    public let category: String
    public let title: String
    public let cause: String
    /// Confidence in a candidate explanation, not a probability or confirmed causation.
    public let confidence: String
    public let evidence: [String]
    public let advice: String
    public let portID: String?
    public let deviceID: String?
    public let metricID: String?
    public let eventIDs: [UUID]

    public init(id: UUID = UUID(), time: Date, category: String, title: String, cause: String,
                confidence: String, evidence: [String], advice: String, portID: String? = nil,
                deviceID: String? = nil, metricID: String? = nil, eventIDs: [UUID] = []) {
        self.id = id; self.time = time; self.category = category; self.title = title
        self.cause = cause; self.confidence = confidence; self.evidence = evidence; self.advice = advice
        self.portID = portID; self.deviceID = deviceID; self.metricID = metricID; self.eventIDs = eventIDs
    }
}

public struct DiagnosticBatch: Sendable {
    public let events: [DiagnosticEvent]
    public let diagnoses: [Diagnosis]
    public let notifications: [Diagnosis]

    public init(events: [DiagnosticEvent], diagnoses: [Diagnosis], notifications: [Diagnosis]) {
        self.events = events; self.diagnoses = diagnoses; self.notifications = notifications
    }
}

/// Thresholds describe observations. The notification switches never disable diagnosis.
/// Durations are seconds, power is measured watts, temperatures are Celsius, and
/// percentage thresholds are in 0...100 (20 means a twenty-percent decrease).
public struct AlertRules: Codable, Sendable, Equatable {
    public var notificationsEnabled = false
    public var disconnectAlertsEnabled = true
    public var protocolAlertsEnabled = true
    public var powerAlertsEnabled = true
    public var temperatureAlertsEnabled = true
    public var disconnectThreshold = 3
    public var disconnectWindowSeconds: Double = 120
    public var protocolDropPercent: Double = 20
    public var powerChangeWatts: Double = 20
    public var powerChangePercent: Double = 40
    public var voltageDeviationPercent: Double = 10
    public var highTemperatureCelsius: Double = 90
    public var batteryTemperatureCelsius: Double = 45
    public var temperatureRiseCelsius: Double = 10
    public var temperatureWindowSeconds: Double = 30
    public var notificationCooldownSeconds: Double = 300
    public var correlationWindowSeconds: Double = 15
    public var maximumSampleGapSeconds: Double = 15

    public init() {}
}
