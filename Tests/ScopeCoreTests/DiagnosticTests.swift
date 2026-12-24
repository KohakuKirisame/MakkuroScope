// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import Testing
import GriefSeed

private let diagnosticStart = Date(timeIntervalSince1970: 1_800_000_000)
private func diagnosticTime(_ seconds: Double) -> Date { diagnosticStart.addingTimeInterval(seconds) }
private func diagnosticPort(_ connected: Bool?, id: String = "USB-C 1", rate: Double? = nil,
                            session: String? = "same-session", counters: [String: UInt64] = [:]) -> DiagnosticPortReading {
    .init(id: id, connected: connected, sessionID: session, protocols: ["USB 3"],
          links: [.init(name: "USB 3", active: connected, transmitGbps: rate)], counters: counters)
}
private func diagnosticDevice(_ id: String = "controller/port/device", port: String? = "USB-C 1") -> DiagnosticDeviceReading {
    .init(id: id, name: "USB device", portID: port, modelID: "1234:5678", negotiatedGbps: 5)
}

@Test func diagnosticMissingInventoriesNeverBecomeDisconnects() {
    var engine = DiagnosticEngine()
    let rules = AlertRules()
    _ = engine.observe(.init(time: diagnosticTime(0), ports: [diagnosticPort(true)], devices: [diagnosticDevice()]), rules: rules)
    let missing = engine.observe(.init(time: diagnosticTime(2)), rules: rules)
    let returned = engine.observe(.init(time: diagnosticTime(4), ports: [diagnosticPort(false)], devices: []), rules: rules)
    #expect(missing.events.isEmpty && returned.events.isEmpty)
    _ = engine.observe(.init(time: diagnosticTime(6), ports: [diagnosticPort(true)]), rules: rules)
    _ = engine.observe(.init(time: diagnosticTime(8), ports: [diagnosticPort(nil)]), rules: rules)
    let unknown = engine.observe(.init(time: diagnosticTime(10), ports: [diagnosticPort(false)]), rules: rules)
    #expect(unknown.events.isEmpty)
}

@Test func diagnosticDuplicateRoutesDoNotManufactureHotplug() {
    var engine = DiagnosticEngine()
    let rules = AlertRules(), device = diagnosticDevice()
    _ = engine.observe(.init(time: diagnosticTime(0), devices: [device]), rules: rules)
    let ambiguous = engine.observe(.init(time: diagnosticTime(2), devices: [device, device]), rules: rules)
    let clear = engine.observe(.init(time: diagnosticTime(4), devices: [device]), rules: rules)
    #expect(ambiguous.events.isEmpty && clear.events.isEmpty)
    let removed = engine.observe(.init(time: diagnosticTime(6), devices: []), rules: rules)
    #expect(removed.events.map(\.kind) == ["device.disconnected"])
    #expect(removed.events.first?.deviceID == device.id)
}

@Test func diagnosticHubRemovalCountsOnceAndNotificationsCoolDown() {
    var engine = DiagnosticEngine(), rules = AlertRules()
    rules.notificationsEnabled = true
    let devices = (1...3).map { diagnosticDevice("hub/device\($0)") }
    var batches: [DiagnosticBatch] = []
    for cycle in 0..<4 {
        _ = engine.observe(.init(time: diagnosticTime(Double(cycle * 4)), ports: [diagnosticPort(true)], devices: devices), rules: rules)
        batches.append(engine.observe(.init(time: diagnosticTime(Double(cycle * 4 + 2)),
                                            ports: [diagnosticPort(false)], devices: []), rules: rules))
    }
    #expect(batches[0].events.filter { $0.kind.hasSuffix("disconnected") }.count == 4)
    #expect(batches[0].notifications.isEmpty && batches[1].notifications.isEmpty)
    #expect(batches[2].notifications.count == 1)
    #expect(batches[2].notifications.first?.category == "disconnect")
    #expect(batches[3].notifications.isEmpty)
    #expect(batches[3].diagnoses.contains { $0.category == "disconnect" })
}

@Test func diagnosticDisconnectWindowExpiresAndSwitchesOnlyAffectNotifications() {
    var engine = DiagnosticEngine(), rules = AlertRules()
    rules.notificationsEnabled = true
    rules.disconnectThreshold = 2
    rules.disconnectWindowSeconds = 5
    for cycle in 0..<2 {
        _ = engine.observe(.init(time: diagnosticTime(Double(cycle * 8)), ports: [diagnosticPort(true)]), rules: rules)
        let batch = engine.observe(.init(time: diagnosticTime(Double(cycle * 8 + 2)), ports: [diagnosticPort(false)]), rules: rules)
        #expect(batch.notifications.isEmpty)
    }
    rules.disconnectAlertsEnabled = false
    _ = engine.observe(.init(time: diagnosticTime(12), ports: [diagnosticPort(true)]), rules: rules)
    let disabled = engine.observe(.init(time: diagnosticTime(14), ports: [diagnosticPort(false)]), rules: rules)
    #expect(disabled.diagnoses.contains { $0.category == "disconnect" })
    #expect(disabled.notifications.isEmpty)
}

@Test func diagnosticCounterResetsAndIndependentRootsStayDistinct() {
    var engine = DiagnosticEngine(), rules = AlertRules()
    rules.notificationsEnabled = true
    _ = engine.observe(.init(time: diagnosticTime(0), ports: [diagnosticPort(true, counters: ["errors": UInt64.max])]), rules: rules)
    let reset = engine.observe(.init(time: diagnosticTime(2), ports: [diagnosticPort(true, counters: ["errors": 0])]), rules: rules)
    #expect(reset.events.map(\.kind) == ["interface.counter-reset"])
    #expect(reset.diagnoses.isEmpty && reset.notifications.isEmpty)
    _ = engine.observe(.init(time: diagnosticTime(4), ports: [diagnosticPort(true, counters: ["hs/link": 0, "ss/link": 0, "unexpected-disconnects": 0])]), rules: rules)
    let delta = engine.observe(.init(time: diagnosticTime(6), ports: [diagnosticPort(true, counters: ["hs/link": 1, "ss/link": 1, "unexpected-disconnects": 3])]), rules: rules)
    #expect(delta.events.filter { $0.kind == "interface.error" }.count == 2)
    #expect(delta.events.contains { $0.detail.hasPrefix("hs/link: +1") })
    #expect(delta.events.contains { $0.detail.hasPrefix("ss/link: +1") })
    #expect(delta.notifications.contains { $0.category == "disconnect" })
}

@Test func diagnosticProtocolRatesRequireContinuousKnownActiveLinks() {
    var engine = DiagnosticEngine(), rules = AlertRules()
    rules.notificationsEnabled = true
    _ = engine.observe(.init(time: diagnosticTime(0), ports: [diagnosticPort(true, rate: 10)]), rules: rules)
    let degraded = engine.observe(.init(time: diagnosticTime(2), ports: [diagnosticPort(true, rate: 5)]), rules: rules)
    #expect(degraded.events.contains { $0.kind == "protocol.downgraded" })
    #expect(degraded.notifications.first?.category == "protocol")
    let differentSession = engine.observe(.init(time: diagnosticTime(4), ports: [diagnosticPort(true, rate: 0.48, session: "new")]), rules: rules)
    #expect(differentSession.events.isEmpty)
    _ = engine.observe(.init(time: diagnosticTime(6), ports: [diagnosticPort(true, rate: nil, session: "new")]), rules: rules)
    let afterMissing = engine.observe(.init(time: diagnosticTime(8), ports: [diagnosticPort(true, rate: 0.012, session: "new")]), rules: rules)
    #expect(afterMissing.events.isEmpty)
}

@Test func diagnosticPowerKeepsRealZeroesAndRequiresTwoVoltageReadings() {
    var engine = DiagnosticEngine(), rules = AlertRules()
    rules.notificationsEnabled = true
    func input(_ watts: Double?, volts: Double? = nil) -> [DiagnosticPowerReading] {
        [.init(metricID: "power.system-input", name: "System DC input", portID: "USB-C 1",
               watts: watts, volts: volts, fixedContractVolts: 20)]
    }
    _ = engine.observe(.init(time: diagnosticTime(0), power: input(30, volts: 20)), rules: rules)
    let zero = engine.observe(.init(time: diagnosticTime(2), power: input(0, volts: 17)), rules: rules)
    #expect(zero.events.contains { $0.kind == "power.fluctuation" && $0.detail.contains("→ 0 W") })
    #expect(!zero.events.contains { $0.kind == "power.voltage" })
    let sustained = engine.observe(.init(time: diagnosticTime(4), power: input(0, volts: 17)), rules: rules)
    #expect(sustained.events.contains { $0.kind == "power.voltage" })
    let unchanged = engine.observe(.init(time: diagnosticTime(6), power: input(0, volts: 17)), rules: rules)
    #expect(unchanged.events.isEmpty)
    let recovered = engine.observe(.init(time: diagnosticTime(8), power: input(0, volts: 20)), rules: rules)
    #expect(recovered.events.contains { $0.kind == "power.recovered" })
    _ = engine.observe(.init(time: diagnosticTime(10), power: input(nil)), rules: rules)
    let missing = engine.observe(.init(time: diagnosticTime(12), power: input(40, volts: 17)), rules: rules)
    #expect(missing.events.isEmpty)
}

@Test func diagnosticContractLimitsRemainSeparateFromMeasuredPower() {
    var engine = DiagnosticEngine()
    let rules = AlertRules()
    func contracts(_ volts: Double) -> [DiagnosticContractReading] {
        [.init(portID: "USB-C 1", kind: "selected", source: "Registry PDO", volts: volts, amps: 3, watts: volts * 3),
         .init(portID: "USB-C 1", kind: "controller", source: "SMC limit", volts: volts, amps: 3, watts: volts * 3)]
    }
    _ = engine.observe(.init(time: diagnosticTime(0), powerSource: "AC", contracts: contracts(20)), rules: rules)
    let changed = engine.observe(.init(time: diagnosticTime(2), powerSource: "Battery", contracts: contracts(15)), rules: rules)
    #expect(changed.events.filter { $0.kind == "power.contract" }.count == 2)
    #expect(changed.events.contains { $0.kind == "power.source" })
    #expect(!changed.events.contains { $0.kind == "power.fluctuation" })
    #expect(changed.diagnoses.isEmpty)
}

@Test func diagnosticTemperaturesUseHysteresisUnitsAndBatteryThreshold() {
    var engine = DiagnosticEngine(), rules = AlertRules()
    rules.notificationsEnabled = true
    rules.temperatureRiseCelsius = 50
    func reading(_ value: Double?) -> [DiagnosticTemperatureReading] {
        [.init(metricID: "smc.TB0T", name: "Battery", celsius: value, isBattery: true)]
    }
    let high = engine.observe(.init(time: diagnosticTime(0), temperatures: reading(46)), rules: rules)
    #expect(high.events.first?.metricID == "smc.TB0T")
    #expect(high.notifications.count == 1)
    #expect(high.events.first?.detail.contains("45 °C") == true)
    let near = engine.observe(.init(time: diagnosticTime(2), temperatures: reading(44)), rules: rules)
    let still = engine.observe(.init(time: diagnosticTime(4), temperatures: reading(46)), rules: rules)
    #expect(near.events.isEmpty && still.events.isEmpty)
    let recovered = engine.observe(.init(time: diagnosticTime(6), temperatures: reading(40)), rules: rules)
    #expect(recovered.events.first?.kind == "temperature.recovered")
    let repeated = engine.observe(.init(time: diagnosticTime(8), temperatures: reading(46)), rules: rules)
    #expect(!repeated.diagnoses.isEmpty && repeated.notifications.isEmpty)
    let invalid = engine.observe(.init(time: diagnosticTime(10), temperatures: reading(.nan)), rules: rules)
    #expect(invalid.events.isEmpty)
}

@Test func diagnosticRapidTemperatureRiseResetsAcrossMissingReadings() {
    var engine = DiagnosticEngine()
    let rules = AlertRules()
    func reading(_ value: Double?) -> [DiagnosticTemperatureReading] {
        [.init(metricID: "smc.Tp01", name: "CPU family", celsius: value)]
    }
    _ = engine.observe(.init(time: diagnosticTime(0), temperatures: reading(40)), rules: rules)
    let rise = engine.observe(.init(time: diagnosticTime(2), temperatures: reading(55)), rules: rules)
    #expect(rise.events.contains { $0.kind == "temperature.rise" })
    #expect(rise.notifications.isEmpty && !rise.diagnoses.isEmpty)
    _ = engine.observe(.init(time: diagnosticTime(4), temperatures: reading(nil)), rules: rules)
    let restored = engine.observe(.init(time: diagnosticTime(6), temperatures: reading(70)), rules: rules)
    #expect(restored.events.isEmpty)
}

@Test func diagnosticCorrelationUsesTheSamePortAndExplicitUncertainty() throws {
    var engine = DiagnosticEngine()
    let rules = AlertRules()
    _ = engine.observe(.init(time: diagnosticTime(0), ports: [diagnosticPort(true), diagnosticPort(true, id: "USB-C 2")], powerSource: "AC", inputPortID: "USB-C 1"), rules: rules)
    let supply = engine.observe(.init(time: diagnosticTime(2), ports: [diagnosticPort(true), diagnosticPort(true, id: "USB-C 2")], powerSource: "Battery"), rules: rules)
    let otherPort = engine.observe(.init(time: diagnosticTime(4), ports: [diagnosticPort(true), diagnosticPort(false, id: "USB-C 2")], powerSource: "Battery"), rules: rules)
    #expect(otherPort.diagnoses.isEmpty)
    let samePort = engine.observe(.init(time: diagnosticTime(6), ports: [diagnosticPort(false), diagnosticPort(false, id: "USB-C 2")], powerSource: "Battery"), rules: rules)
    let diagnosis = try #require(samePort.diagnoses.first)
    #expect(diagnosis.eventIDs.contains(try #require(supply.events.first?.id)))
    #expect(diagnosis.evidence.contains { $0.contains("causal direction is unconfirmed") })
    #expect(diagnosis.portID == "USB-C 1" && samePort.notifications.isEmpty)
}

@Test func diagnosticCorrelationAlsoFindsEvidenceArrivingAfterDisconnect() {
    var engine = DiagnosticEngine(), rules = AlertRules()
    rules.correlationWindowSeconds = 5
    _ = engine.observe(.init(time: diagnosticTime(0), ports: [diagnosticPort(true)], powerSource: "AC", inputPortID: "USB-C 1"), rules: rules)
    let removed = engine.observe(.init(time: diagnosticTime(2), ports: [diagnosticPort(false)], powerSource: "AC", inputPortID: "USB-C 1"), rules: rules)
    #expect(removed.diagnoses.isEmpty)
    let power = engine.observe(.init(time: diagnosticTime(4), ports: [diagnosticPort(false)], powerSource: "Battery"), rules: rules)
    #expect(power.diagnoses.contains { $0.category == "disconnect" })
    _ = engine.observe(.init(time: diagnosticTime(6), ports: [diagnosticPort(true)], powerSource: "Battery"), rules: rules)
    let expired = engine.observe(.init(time: diagnosticTime(12), ports: [diagnosticPort(false)], powerSource: "Battery"), rules: rules)
    #expect(expired.diagnoses.isEmpty)
}

@Test func diagnosticSleepGapsAndOutOfOrderSnapshotsRestartSafely() {
    var engine = DiagnosticEngine()
    let rules = AlertRules()
    _ = engine.observe(.init(time: diagnosticTime(0), ports: [diagnosticPort(true, rate: 10)]), rules: rules)
    let sleep = engine.lifecycle(sleeping: true, at: diagnosticTime(1), rules: rules)
    let duplicate = engine.lifecycle(sleeping: true, at: diagnosticTime(2), rules: rules)
    let asleep = engine.observe(.init(time: diagnosticTime(3), ports: [diagnosticPort(false)]), rules: rules)
    let wake = engine.lifecycle(sleeping: false, at: diagnosticTime(20), rules: rules)
    let baseline = engine.observe(.init(time: diagnosticTime(21), ports: [diagnosticPort(false)]), rules: rules)
    #expect(sleep.events.first?.kind == "system.sleep" && wake.events.first?.kind == "system.wake")
    #expect(duplicate.events.isEmpty && asleep.events.isEmpty && baseline.events.isEmpty)
    _ = engine.observe(.init(time: diagnosticTime(23), ports: [diagnosticPort(true, rate: 10)]), rules: rules)
    let outOfOrder = engine.observe(.init(time: diagnosticTime(22), ports: [diagnosticPort(false)]), rules: rules)
    #expect(outOfOrder.events.isEmpty)
    let gap = engine.observe(.init(time: diagnosticTime(60), ports: [diagnosticPort(false)]), rules: rules)
    #expect(gap.events.map(\.kind) == ["observation.gap"])
    #expect(gap.diagnoses.isEmpty)
}

@Test func diagnosticLongIntervalsRetainBaselinesWithoutExtendingAlertWindows() {
    var engine = DiagnosticEngine()
    let rules = AlertRules()
    func sample(_ seconds: Double, _ rate: Double, _ temperature: Double) -> DiagnosticObservation {
        .init(time: diagnosticTime(seconds), ports: [diagnosticPort(true, rate: rate)],
              temperatures: [.init(metricID: "smc.Tp01", name: "CPU", celsius: temperature)])
    }
    _ = engine.observe(sample(0, 10, 40), rules: rules, expectedInterval: 60)
    let slow = engine.observe(sample(60.5, 5, 55), rules: rules, expectedInterval: 60)
    #expect(slow.events.map(\.kind) == ["protocol.downgraded"])
    let missed = engine.observe(sample(180, 1, 60), rules: rules, expectedInterval: 60)
    #expect(missed.events.map(\.kind) == ["observation.gap"])
    _ = engine.lifecycle(sleeping: true, at: diagnosticTime(181), rules: rules)
    _ = engine.lifecycle(sleeping: false, at: diagnosticTime(183), rules: rules)
    let awake = engine.observe(sample(184, 0.1, 75), rules: rules, expectedInterval: 60)
    #expect(awake.events.isEmpty)
}

@Test func diagnosticConfiguredGapStillAppliesAtDefaultCadence() {
    var engine = DiagnosticEngine(), rules = AlertRules()
    rules.maximumSampleGapSeconds = 3
    _ = engine.observe(.init(time: diagnosticTime(0), ports: [diagnosticPort(true)]), rules: rules)
    let exact = engine.observe(.init(time: diagnosticTime(3), ports: [diagnosticPort(false)]), rules: rules)
    #expect(exact.events.map(\.kind) == ["port.disconnected"])
    let late = engine.observe(.init(time: diagnosticTime(6.25), ports: [diagnosticPort(true)]), rules: rules)
    #expect(late.events.map(\.kind) == ["observation.gap"])
}

@Test func diagnosticFastSamplingPreservesFullTemperatureWindow() {
    var engine = DiagnosticEngine(), rules = AlertRules()
    rules.temperatureWindowSeconds = 600
    func sample(_ seconds: Double, _ value: Double) -> DiagnosticObservation {
        .init(time: diagnosticTime(seconds), temperatures: [.init(metricID: "smc.Tp01", name: "CPU", celsius: value)])
    }
    for step in 0..<1200 {
        _ = engine.observe(sample(Double(step) / 2, step == 0 ? 40 : 45), rules: rules, expectedInterval: 0.5)
    }
    let rise = engine.observe(sample(600, 50), rules: rules, expectedInterval: 0.5)
    #expect(rise.events.map(\.kind) == ["temperature.rise"])
}

@Test func diagnosticEventsAndRulesRoundTripForTheRecorder() throws {
    let event = DiagnosticEvent(time: diagnosticStart, kind: "marker", title: "Run", detail: "Test load", portID: "USB-C 1", deviceID: "controller/device", metricID: "smc.TB0T")
    let decoded = try JSONDecoder().decode(DiagnosticEvent.self, from: JSONEncoder().encode(event))
    #expect(decoded.id == event.id && decoded.deviceID == event.deviceID && decoded.metricID == event.metricID)
    var rules = AlertRules()
    rules.notificationCooldownSeconds = 42
    let decodedRules = try JSONDecoder().decode(AlertRules.self, from: JSONEncoder().encode(rules))
    #expect(decodedRules == rules)
}

@Test func diagnosticCardRemovalAndEthernetLinkLossGiveSpecificAdvice() throws {
    var engine = DiagnosticEngine()
    var rules = AlertRules()
    rules.disconnectThreshold = 1
    func sample(_ active: Bool, _ time: Double) -> DiagnosticObservation {
        .init(time: diagnosticTime(time), ports: [
            .init(id: "SDXC 1", connected: active, kind: .sdxc),
            .init(id: "Ethernet 1", connected: active, kind: .ethernet)
        ])
    }
    _ = engine.observe(sample(true, 0), rules: rules)
    let change = engine.observe(sample(false, 2), rules: rules)
    let sd = try #require(change.diagnoses.first { $0.portID == "SDXC 1" })
    #expect(sd.advice.contains("Finder") && !sd.advice.contains("cable"))
    let link = try #require(change.diagnoses.first { $0.portID == "Ethernet 1" })
    #expect(link.advice.contains("switch port"))
    #expect(change.events.contains { $0.title == "Ethernet 1 · Link down" })
}
