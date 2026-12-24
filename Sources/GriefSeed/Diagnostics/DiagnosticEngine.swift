// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import ScopeCore
import Susuwatari

/// Stateful, offline observation analysis. Its owner serializes calls alongside sampling.
public struct DiagnosticEngine: Sendable {
    private struct TemperaturePoint: Sendable { let time: Date; let value: Double }
    private struct Disconnect: Sendable { let event: DiagnosticEvent; let count: Int }
    private struct Candidate { let diagnosis: Diagnosis; let mayNotify: Bool; let key: String }
    private var previous: DiagnosticObservation?
    private var latestTime: Date?
    private var sleeping = false
    private var recent: [DiagnosticEvent] = []
    private var disconnects: [String: [Disconnect]] = [:]
    private var temperatures: [String: [TemperaturePoint]] = [:]
    private var highTemperatures = Set<String>()
    private var risingTemperatures = Set<String>()
    private var voltageAlerts: [String: String] = [:]
    private var notifiedAt: [String: Date] = [:]
    private var notifiedEvents: [UUID: Date] = [:]

    public init() {}

    /// Do not include events that preceded consent in a new recording.
    /// The notification cooldown still spans consecutive sessions.
    public mutating func beginRecording() {
        resetObservations()
    }

    public mutating func observe(_ snapshot: Snapshot, rules: AlertRules,
                                 expectedInterval: TimeInterval = SamplingInterval.standard) -> DiagnosticBatch {
        observe(DiagnosticObservation(snapshot), rules: rules, expectedInterval: expectedInterval)
    }

    public mutating func observe(_ observation: DiagnosticObservation, rules: AlertRules,
                                 expectedInterval: TimeInterval = SamplingInterval.standard) -> DiagnosticBatch {
        let time = observation.time
        guard !sleeping, time.timeIntervalSince1970.isFinite,
              latestTime.map({ time > $0 }) ?? true else { return empty }
        let limits = Limits(rules, expectedInterval: expectedInterval)
        var events: [DiagnosticEvent] = []
        if let previous, time.timeIntervalSince(previous.time) > limits.gap {
            events.append(.init(time: time, kind: "observation.gap", title: "Observation resumed",
                detail: "The sampling gap was \(number(time.timeIntervalSince(previous.time))) s. Comparison baselines restarted."))
            resetObservations()
        }
        prune(at: time, limits: limits)
        if let previous {
            events += portEvents(observation, previous: previous, limits: limits)
            events += deviceEvents(observation, previous: previous, limits: limits)
            events += powerEvents(observation, previous: previous, limits: limits)
        }
        events += temperatureEvents(observation, limits: limits)
        if let state = observation.thermalState,
           previous?.thermalState != state,
           previous?.thermalState != nil || isThermalStress(state) {
            events.append(.init(time: time, kind: "thermal.changed", title: "System thermal state changed",
                detail: "macOS reports \(state) thermal pressure\(previous?.thermalState.map { " (previously \($0))" } ?? "")."))
        }
        recordDisconnects(events, current: observation, previous: previous, limits: limits)
        previous = observation
        latestTime = time
        recent += events
        // Bound memory even with malformed or unusually large input inventories.
        if recent.count > 4_096 { recent.removeFirst(recent.count - 4_096) }
        let candidates = analyze(events, observation: observation, limits: limits)
        return finish(events, candidates: candidates, rules: rules, limits: limits)
    }

    public mutating func lifecycle(sleeping: Bool, at time: Date, rules: AlertRules) -> DiagnosticBatch {
        guard time.timeIntervalSince1970.isFinite,
              latestTime.map({ time >= $0 }) ?? true, self.sleeping != sleeping else { return empty }
        self.sleeping = sleeping
        latestTime = time
        resetObservations()
        let event = DiagnosticEvent(time: time, kind: sleeping ? "system.sleep" : "system.wake",
            title: sleeping ? "System sleeping" : "System awake",
            detail: sleeping ? "Observation paused for system sleep." : "Observation resumed with new comparison baselines.")
        return .init(events: [event], diagnoses: [], notifications: [])
    }

    private var empty: DiagnosticBatch { .init(events: [], diagnoses: [], notifications: []) }

    private mutating func resetObservations() {
        previous = nil; recent.removeAll(); disconnects.removeAll(); temperatures.removeAll()
        highTemperatures.removeAll(); risingTemperatures.removeAll(); voltageAlerts.removeAll()
    }

    private mutating func prune(at time: Date, limits: Limits) {
        recent.removeAll { time.timeIntervalSince($0.time) > limits.correlation }
        for key in Array(disconnects.keys) {
            disconnects[key]?.removeAll { time.timeIntervalSince($0.event.time) > limits.disconnectWindow }
            if disconnects[key]?.isEmpty == true { disconnects[key] = nil }
        }
        notifiedAt = notifiedAt.filter { time.timeIntervalSince($0.value) < limits.cooldown }
        notifiedEvents = notifiedEvents.filter { time.timeIntervalSince($0.value) < max(limits.cooldown, limits.correlation) }
    }

    private func portEvents(_ current: DiagnosticObservation, previous: DiagnosticObservation, limits: Limits) -> [DiagnosticEvent] {
        guard let ports = current.ports, let oldPorts = previous.ports else { return [] }
        let old = unique(oldPorts, id: \.id)
        var events: [DiagnosticEvent] = []
        for (id, port) in unique(ports, id: \.id).sorted(by: { $0.key < $1.key }) {
            guard let before = old[id] else { continue }
            func add(_ kind: String, _ title: String, _ detail: String, metric: String? = nil) {
                events.append(.init(time: current.time, kind: kind, title: title, detail: detail, portID: id, metricID: metric))
            }
            if let was = before.connected, let now = port.connected, was != now {
                let event = now ? "port.connected" : "port.disconnected"
                switch port.kind {
                case .sdxc:
                    add(event, id + " · " + (now ? "Card inserted" : "Card removed"),
                        "Card present: " + (now ? "Yes" : "No"))
                case .ethernet:
                    add(event, id + " · " + (now ? "Link up" : "Link down"),
                        now ? "Ethernet link established." : "A cable can be plugged in without an active link.")
                default:
                    add(event, "\(id) \(now ? "connected" : "disconnected")",
                        "The connector explicitly reported a \(now ? "connected" : "disconnected") state.")
                }
            }
            // Inventory omission or unknown connection state never means disconnect.
            if before.connected == true, port.connected == true, before.sessionID == port.sessionID {
                if let beforeProtocols = before.protocols, let nowProtocols = port.protocols,
                   Set(beforeProtocols) != Set(nowProtocols) {
                    add("protocol.changed", "\(id) active protocols changed",
                        "Reported transports: \(list(beforeProtocols)) → \(list(nowProtocols)).")
                }
                let oldLinks = unique(before.links, id: \.name)
                let newLinks = unique(port.links, id: \.name)
                for (name, link) in newLinks.sorted(by: { $0.key < $1.key }) {
                    guard let prior = oldLinks[name] else { continue }
                    if let was = prior.active, let active = link.active, was != active {
                        add("protocol.changed", "\(id) protocol activity changed",
                            "\(name) explicitly reported \(active ? "active" : "inactive").")
                    }
                    guard link.active == true, prior.active == true else { continue }
                    for (direction, oldRate, newRate) in [("transmit", prior.transmitGbps, link.transmitGbps),
                                                        ("receive", prior.receiveGbps, link.receiveGbps)] {
                        guard let a = positive(oldRate), let b = positive(newRate), abs(a - b) > 0.001 else { continue }
                        let degraded = b < a && (a - b) / a * 100 >= limits.protocolDrop
                        add(degraded ? "protocol.downgraded" : "protocol.rate", "\(id) link rate \(degraded ? "decreased" : "changed")",
                            "\(name) \(direction) signaling: \(number(a)) → \(number(b)) Gb/s during a continuous connection.",
                            metric: "link." + id + "." + name + (direction == "receive" ? ".rx" : ""))
                    }
                }
                // A switch between different reported data protocols is comparable
                // only when both provide an actual negotiated signaling rate.
                let oldNames = Set(before.links.filter { $0.active == true && dataLink($0.name) }.map(\.name))
                let newNames = Set(port.links.filter { $0.active == true && dataLink($0.name) }.map(\.name))
                if !oldNames.isEmpty, !newNames.isEmpty, oldNames.isDisjoint(with: newNames),
                   let a = dataRate(before.links), let b = dataRate(port.links), b < a,
                   (a - b) / a * 100 >= limits.protocolDrop {
                    add("protocol.downgraded", "\(id) negotiated a slower data protocol",
                        "Reported active data-link signaling decreased from \(number(a)) to \(number(b)) Gb/s; protocol sets changed.")
                }
            }
            for key in port.counters.keys.sorted() {
                guard let a = before.counters[key], let b = port.counters[key], a != b else { continue }
                if b < a {
                    add("interface.counter-reset", "\(id) counter restarted",
                        "\(key): \(a) → \(b). A fresh counter baseline starts here.")
                } else {
                    let kind = key == "overcurrent" ? "power.overcurrent" : key == "unexpected-disconnects" ? "interface.disconnect" : "interface.error"
                    add(kind, "\(id) interface counter increased",
                        "\(key): +\(b - a) (\(a) → \(b)). Each named counter is independent.")
                }
            }
        }
        return events
    }

    private func deviceEvents(_ current: DiagnosticObservation, previous: DiagnosticObservation, limits: Limits) -> [DiagnosticEvent] {
        guard let devices = current.devices, let oldDevices = previous.devices else { return [] }
        let old = unique(oldDevices, id: \.id), new = unique(devices, id: \.id)
        guard old.count == oldDevices.count, new.count == devices.count else { return [] }
        let oldPorts = unique(previous.ports ?? [], id: \.id), newPorts = unique(current.ports ?? [], id: \.id)
        var events: [DiagnosticEvent] = []
        for id in Set(old.keys).union(new.keys).sorted() {
            let a = old[id], b = new[id]
            let replaced = a?.modelID != nil && b?.modelID != nil && a?.modelID != b?.modelID
            if let a, b == nil || replaced {
                events.append(.init(time: current.time, kind: "device.disconnected", title: "USB device removed",
                    detail: "\(a.name) disappeared from a successfully read USB topology.", portID: a.portID, deviceID: id))
            }
            if let b, a == nil || replaced {
                events.append(.init(time: current.time, kind: "device.connected", title: "USB device attached",
                    detail: "\(b.name) appeared in a successfully read USB topology.", portID: b.portID, deviceID: id))
            }
            let portContinuity: Bool
            if let portID = b?.portID, let beforePort = oldPorts[portID], let port = newPorts[portID] {
                portContinuity = beforePort.connected == true && port.connected == true && beforePort.sessionID == port.sessionID
            } else { portContinuity = true }
            if !replaced, portContinuity, let a, let b, a.portID == b.portID,
               let oldRate = positive(a.negotiatedGbps), let rate = positive(b.negotiatedGbps),
               oldRate > rate, (oldRate - rate) / oldRate * 100 >= limits.protocolDrop {
                events.append(.init(time: current.time, kind: "protocol.downgraded", title: "USB device link rate decreased",
                    detail: "\(b.name): reported signaling \(number(oldRate)) → \(number(rate)) Gb/s.", portID: b.portID, deviceID: id, metricID: "usb.speed." + id))
            }
        }
        return events
    }

    private mutating func powerEvents(_ current: DiagnosticObservation, previous: DiagnosticObservation, limits: Limits) -> [DiagnosticEvent] {
        var events: [DiagnosticEvent] = []
        if let a = previous.powerSource, let b = current.powerSource, a != b {
            events.append(.init(time: current.time, kind: "power.source", title: "System power source changed",
                detail: "macOS power source: \(a) → \(b).", portID: current.inputPortID ?? previous.inputPortID))
        }
        let oldContracts = unique(previous.contracts ?? [], id: \.id)
        for (id, contract) in unique(current.contracts ?? [], id: \.id).sorted(by: { $0.key < $1.key }) {
            guard let before = oldContracts[id], before.source == contract.source else { continue }
            var changed: [String] = []
            for (unit, a, b) in [("V", before.volts, contract.volts), ("A", before.amps, contract.amps), ("W", before.watts, contract.watts)] {
                if let a = finite(a), let b = finite(b), abs(a - b) > 0.01 {
                    changed.append("\(number(a)) → \(number(b)) \(unit)")
                }
            }
            if !changed.isEmpty {
                events.append(.init(time: current.time, kind: "power.contract", title: "\(contract.portID) power contract changed",
                    detail: "\(contract.kind) contract: \(changed.joined(separator: "; ")). Negotiated limits from \(contract.source).",
                    portID: contract.portID, metricID: contract.kind == "selected"
                        ? "contract." + contract.portID.replacingOccurrences(of: " ", with: "-") : nil))
            }
        }
        let oldPower = unique(previous.power ?? [], id: \.metricID)
        let newPower = unique(current.power ?? [], id: \.metricID)
        voltageAlerts = voltageAlerts.filter { newPower[$0.key]?.volts != nil }
        for (id, reading) in newPower.sorted(by: { $0.key < $1.key }) {
            guard let before = oldPower[id], before.portID == reading.portID else {
                voltageAlerts[id] = nil; continue
            }
            if let a = finite(before.watts), let b = finite(reading.watts),
               abs(b - a) >= limits.powerWatts, abs(b - a) / max(abs(a), 1) * 100 >= limits.powerPercent {
                events.append(.init(time: current.time, kind: "power.fluctuation", title: "Measured power changed",
                    detail: "\(reading.name): \(number(a)) → \(number(b)) W in \(number(current.time.timeIntervalSince(previous.time))) s.",
                    portID: reading.portID, metricID: id))
            }
            guard let contract = positive(reading.fixedContractVolts), let oldContract = positive(before.fixedContractVolts),
                  abs(contract - oldContract) < 0.01,
                  let a = finite(before.volts), let b = finite(reading.volts), a >= 0, b >= 0 else {
                voltageAlerts[id] = nil; continue
            }
            let oldDeviation = (a - contract) / contract * 100, deviation = (b - contract) / contract * 100
            let direction = deviation < 0 ? "below" : "above"
            if abs(deviation) >= limits.voltagePercent, abs(oldDeviation) >= limits.voltagePercent,
               oldDeviation * deviation > 0, voltageAlerts[id] != direction {
                voltageAlerts[id] = direction
                events.append(.init(time: current.time, kind: "power.voltage", title: "Measured voltage differs from the fixed contract",
                    detail: "\(reading.name): \(number(b)) V, \(number(abs(deviation)))% \(direction) the \(number(contract)) V fixed PDO in two consecutive samples.",
                    portID: reading.portID, metricID: reading.voltageMetricID))
            } else if abs(deviation) < limits.voltagePercent * 0.7, voltageAlerts.removeValue(forKey: id) != nil {
                events.append(.init(time: current.time, kind: "power.recovered", title: "Measured voltage recovered",
                    detail: "\(reading.name): \(number(b)) V at a \(number(contract)) V fixed PDO.", portID: reading.portID, metricID: reading.voltageMetricID))
            }
        }
        return events
    }

    private mutating func temperatureEvents(_ current: DiagnosticObservation, limits: Limits) -> [DiagnosticEvent] {
        let readings = unique(current.temperatures ?? [], id: \.metricID)
        let valid = Set(readings.compactMap { id, reading in validTemperature(reading.celsius) == nil ? nil : id })
        temperatures = temperatures.filter { valid.contains($0.key) }
        highTemperatures.formIntersection(valid); risingTemperatures.formIntersection(valid)
        var events: [DiagnosticEvent] = []
        for (id, reading) in readings.sorted(by: { $0.key < $1.key }) {
            guard let celsius = validTemperature(reading.celsius) else { continue }
            let threshold = reading.isBattery ? limits.batteryTemperature : limits.temperature
            if celsius >= threshold, highTemperatures.insert(id).inserted {
                events.append(.init(time: current.time, kind: "temperature.high", title: "Temperature crossed the configured threshold",
                    detail: "\(reading.name): \(number(celsius)) °C; configured threshold \(number(threshold)) °C.", metricID: id))
            } else if celsius < threshold - 2, highTemperatures.remove(id) != nil {
                events.append(.init(time: current.time, kind: "temperature.recovered", title: "Temperature returned below the threshold",
                    detail: "\(reading.name): \(number(celsius)) °C.", metricID: id))
            }
            var history = temperatures.removeValue(forKey: id) ?? []
            let cutoff = current.time.addingTimeInterval(-limits.temperatureWindow)
            history.removeFirst(history.prefix { $0.time < cutoff }.count)
            if let first = history.first {
                let rise = celsius - first.value
                if rise >= limits.temperatureRise, risingTemperatures.insert(id).inserted {
                    events.append(.init(time: current.time, kind: "temperature.rise", title: "Temperature rose quickly",
                        detail: "\(reading.name): +\(number(rise)) °C in \(number(current.time.timeIntervalSince(first.time))) s (\(number(first.value)) → \(number(celsius)) °C).", metricID: id))
                } else if rise < limits.temperatureRise * 0.5 { risingTemperatures.remove(id) }
            } else { risingTemperatures.remove(id) }
            history.append(.init(time: current.time, value: celsius))
            if history.count > limits.temperatureCapacity { history.removeFirst(history.count - limits.temperatureCapacity) }
            temperatures[id] = history
        }
        return events
    }

    private mutating func recordDisconnects(_ events: [DiagnosticEvent], current: DiagnosticObservation,
                                           previous: DiagnosticObservation?, limits: Limits) {
        var groups: [String: Disconnect] = [:]
        for event in events where event.kind == "port.disconnected" || event.kind == "device.disconnected" {
            let key = endpoint(event)
            // One upstream removal may remove an entire hub tree in the same sample.
            if groups[key] == nil || event.kind == "port.disconnected" { groups[key] = .init(event: event, count: 1) }
        }
        if let oldPorts = previous?.ports, let ports = current.ports {
            // Fault deltas are recorded as separate counters. The observed removal
            // and its hardware counter increment describe at most the larger count.
            let old = unique(oldPorts, id: \.id), new = unique(ports, id: \.id)
            for event in events where event.kind == "interface.disconnect" {
                guard let portID = event.portID,
                      let a = old[portID]?.counters["unexpected-disconnects"],
                      let b = new[portID]?.counters["unexpected-disconnects"], b > a else { continue }
                let count = Int(min(b - a, UInt64(limits.disconnectCount)))
                let key = endpoint(event)
                if count > (groups[key]?.count ?? 0) { groups[key] = .init(event: event, count: count) }
            }
        }
        for (key, incident) in groups {
            disconnects[key, default: []].append(incident)
            if disconnects[key]!.count > 1_024 { disconnects[key]!.removeFirst(disconnects[key]!.count - 1_024) }
        }
    }

    private func analyze(_ events: [DiagnosticEvent], observation: DiagnosticObservation, limits: Limits) -> [Candidate] {
        let thermalState = observation.thermalState
        var candidates: [String: Candidate] = [:]
        for event in events {
            let context = recent.filter { related($0, to: event) }
            let fault = context.contains { $0.kind == "interface.error" || $0.kind == "interface.disconnect" }
            let supply = context.contains { ["power.voltage", "power.overcurrent", "power.source", "power.contract"].contains($0.kind) }
            let power = supply || context.contains { $0.kind == "power.fluctuation" }
            let heat = context.contains { $0.kind == "temperature.high" || $0.kind == "temperature.rise" || ($0.kind == "thermal.changed" && isThermalStress(thermalState)) }
            let lost = context.contains { $0.kind == "port.disconnected" || $0.kind == "device.disconnected" }
            let counts = disconnects[endpoint(event)] ?? []
            let disconnectCount = counts.reduce(0) { $0 + $1.count }
            let frequent = disconnectCount >= limits.disconnectCount
            var category: String, title: String, cause: String, confidence: String, advice: String
            var notify = true
            switch event.kind {
            case "port.disconnected", "device.disconnected":
                guard frequent || power || fault || heat else { continue }
                category = "disconnect"; title = frequent ? "Repeated connection interruptions" : "Connection interruption with nearby changes"
                let kind = observation.ports?.first { $0.id == event.portID }?.kind
                if kind == .sdxc {
                    cause = "Card removal or intermittent contact can interrupt the reader."
                    confidence = "Low"
                    advice = "Eject the card in Finder before removing it. Compare another card in the same slot."
                } else if kind == .ethernet {
                    cause = "The Ethernet link dropped. The adapter, cable or switch port may have changed state."
                    confidence = "Low"
                    advice = "Compare the negotiated mode on both ends and try another switch port or cable."
                } else if power {
                    cause = supply ? "A supply-path change is a candidate explanation for the interruption." :
                        "Measured power changed near the interruption. The disconnect itself could have changed the load."
                    confidence = supply ? "Medium" : "Low"; advice = "Check the charger and dock supply, then repeat with a known-good cable on this port."
                } else if fault {
                    cause = "Link or enumeration instability is a candidate; the connector, cable, hub and device remain possible sources."
                    confidence = "Medium"; advice = "Connect the device directly, then compare another cable and physical port."
                } else if heat {
                    cause = "System thermal stress coincides with the interruption. A shared cause remains possible."
                    confidence = "Low"; advice = "Allow the system to cool and repeat the same workload; compare the connection behavior."
                } else {
                    cause = "Repeated removals can reflect manual reconnection or instability in the cable, connector, hub or device."
                    confidence = "Low"; advice = "Keep the setup still and compare a direct connection using a known-good cable."
                }
                notify = frequent
            case "protocol.downgraded":
                category = "protocol"; title = "Negotiated link rate decreased"
                cause = power ? "A power-path change coincides with slower link negotiation." : fault ?
                    "Reported interface faults support link renegotiation as a candidate explanation." :
                    "Renegotiation, device mode changes or signal quality can explain the lower reported signaling rate."
                confidence = fault || supply ? "Medium" : "Low"
                advice = "Compare the same device and workload using a direct connection and a known-good cable."
            case "power.fluctuation", "power.voltage", "power.overcurrent":
                category = "power"; title = event.kind == "power.fluctuation" ? "Large measured power change" : "Power-path anomaly observed"
                cause = event.kind == "power.fluctuation" ?
                    "A load change, charging control or supply transition can explain the measured power change." :
                    event.kind == "power.overcurrent" ? "The port reports an overcurrent counter increment; the connected load and supply path warrant inspection." :
                    "Voltage regulation, path resistance or load response can explain the sustained difference from the fixed PDO."
                confidence = event.kind == "power.fluctuation" ? "Low" : "Medium"
                advice = "Compare power readings at a steady workload; check the charger, dock supply and cable connections."
            case "temperature.high", "temperature.rise":
                category = "temperature"; title = event.title
                cause = "Workload, cooling conditions or charging activity can explain the observed temperature."
                confidence = "Low"; advice = "Inspect the workload and ventilation, then compare temperatures after the load settles."
            case "thermal.changed":
                guard isThermalStress(thermalState) else { continue }
                category = "temperature"; title = "macOS reports elevated thermal pressure"
                cause = "System thermal pressure can reduce available performance. Its source requires workload and cooling context."
                confidence = "Medium"; advice = "Reduce sustained load and check ventilation; observe whether thermal pressure returns to normal."
            case "interface.error", "interface.disconnect":
                category = frequent && event.kind == "interface.disconnect" ? "disconnect" : "interface"
                title = category == "disconnect" ? "Repeated hardware-reported disconnects" : "Interface fault counter increased"
                cause = power ? "A nearby supply-path change is a candidate contributor to the reported interface faults." :
                    "The named counter reports additional interface faults; the cable, connector, hub, device and driver remain candidates."
                confidence = power ? "Medium" : "Low"
                advice = "Repeat with a direct connection and compare counters with another cable or port."
                notify = category == "disconnect"
            case "power.source", "power.contract":
                guard lost else { continue }
                category = "disconnect"; title = "Power and connection changes occurred together"
                cause = "A supply transition is a candidate explanation; manual unplugging can produce the same event sequence."
                confidence = "Low"; advice = "Keep the connection still and compare with another charger or externally powered dock."
                notify = frequent
            default: continue
            }
            // Keep the full event stream, but bound evidence when many sensors move together.
            let evidenceIDs = Set(context.filter { $0.kind != "interface.counter-reset" }.suffix(12).map(\.id))
            var evidenceEvents = context.filter { $0.id == event.id || evidenceIDs.contains($0.id) }
            if category == "disconnect" {
                let ids = Set(evidenceEvents.map(\.id))
                evidenceEvents += counts.suffix(20).map(\.event).filter { !ids.contains($0.id) }
            }
            evidenceEvents.sort { $0.time < $1.time }
            var evidence = evidenceEvents.map { $0.title + " · " + $0.detail }
            if category == "disconnect" {
                evidence.append("At least \(disconnectCount) observed or hardware-reported interruptions within \(number(limits.disconnectWindow)) s; simultaneous removals on one physical port count as one incident.")
            }
            evidence.append("Timing association within \(number(limits.correlation)) s; causal direction is unconfirmed.")
            let diagnosis = Diagnosis(time: event.time, category: category, title: title, cause: cause,
                confidence: confidence, evidence: evidence, advice: advice, portID: event.portID,
                deviceID: event.deviceID, metricID: event.metricID, eventIDs: evidenceEvents.map(\.id))
            let thermalGroup = event.metricID == "smc.TB0T" ? "battery" : "system"
            let key = category + "/" + endpoint(event) + (category == "temperature" ? "/" + thermalGroup : "")
            if let existing = candidates[key], existing.diagnosis.confidence == "Medium", confidence == "Low" { continue }
            candidates[key] = Candidate(diagnosis: diagnosis, mayNotify: notify, key: key)
        }
        return candidates.keys.sorted().compactMap { candidates[$0] }
    }

    private mutating func finish(_ events: [DiagnosticEvent], candidates: [Candidate], rules: AlertRules, limits: Limits) -> DiagnosticBatch {
        var notifications: [Diagnosis] = []
        for candidate in candidates where candidate.mayNotify && rules.notificationsEnabled {
            let diagnosis = candidate.diagnosis
            let enabled: Bool = switch diagnosis.category {
            case "disconnect": rules.disconnectAlertsEnabled
            case "protocol": rules.protocolAlertsEnabled
            case "power": rules.powerAlertsEnabled
            case "temperature": rules.temperatureAlertsEnabled
            default: false
            }
            guard enabled,
                  notifiedAt[candidate.key].map({ diagnosis.time.timeIntervalSince($0) >= limits.cooldown }) ?? true,
                  !diagnosis.eventIDs.contains(where: { notifiedEvents[$0] != nil }) else { continue }
            notifications.append(diagnosis)
            notifiedAt[candidate.key] = diagnosis.time
            for id in diagnosis.eventIDs { notifiedEvents[id] = diagnosis.time }
        }
        return .init(events: events, diagnoses: candidates.map(\.diagnosis), notifications: notifications)
    }
}

private struct Limits {
    let disconnectCount, temperatureCapacity: Int
    let disconnectWindow, protocolDrop, powerWatts, powerPercent, voltagePercent: Double
    let temperature, batteryTemperature, temperatureRise, temperatureWindow: Double
    let cooldown, correlation, gap: Double

    init(_ rules: AlertRules, expectedInterval: TimeInterval) {
        func bound(_ value: Double, _ range: ClosedRange<Double>, _ defaultValue: Double) -> Double {
            value.isFinite ? min(range.upperBound, max(range.lowerBound, value)) : defaultValue
        }
        disconnectCount = min(1_000, max(1, rules.disconnectThreshold))
        disconnectWindow = bound(rules.disconnectWindowSeconds, 1...3_600, 120)
        protocolDrop = bound(rules.protocolDropPercent, 0.1...100, 20)
        powerWatts = bound(rules.powerChangeWatts, 0.1...2_000, 20)
        powerPercent = bound(rules.powerChangePercent, 0.1...10_000, 40)
        voltagePercent = bound(rules.voltageDeviationPercent, 0.1...100, 10)
        temperature = bound(rules.highTemperatureCelsius, -48...150, 90)
        batteryTemperature = bound(rules.batteryTemperatureCelsius, -48...150, 45)
        temperatureRise = bound(rules.temperatureRiseCelsius, 0.1...100, 10)
        temperatureWindow = bound(rules.temperatureWindowSeconds, 1...600, 30)
        // Keep both ends of a full rise window at the fastest supported cadence.
        temperatureCapacity = max(256, Int((temperatureWindow / SamplingInterval.range.lowerBound).rounded(.up)) + 1)
        cooldown = bound(rules.notificationCooldownSeconds, 0...86_400, 300)
        correlation = bound(rules.correlationWindowSeconds, 0...300, 15)
        gap = SamplingInterval.maximumGap(for: expectedInterval, minimum: bound(rules.maximumSampleGapSeconds, 1...300, 15))
    }
}

private func unique<T>(_ rows: [T], id: KeyPath<T, String>) -> [String: T] {
    Dictionary(grouping: rows, by: { $0[keyPath: id] }).compactMapValues { $0.count == 1 ? $0[0] : nil }
}
private func finite(_ value: Double?) -> Double? { value.flatMap { $0.isFinite ? $0 : nil } }
private func positive(_ value: Double?) -> Double? { finite(value).flatMap { $0 > 0 ? $0 : nil } }
private func validTemperature(_ value: Double?) -> Double? { finite(value).flatMap { (-50...150).contains($0) ? $0 : nil } }
private func number(_ value: Double) -> String { String(format: "%.3g", locale: Locale(identifier: "en_US_POSIX"), value) }
private func list(_ values: [String]) -> String { values.isEmpty ? "none active" : values.sorted().joined(separator: ", ") }
private func isThermalStress(_ state: String?) -> Bool { ["serious", "critical"].contains(state?.lowercased() ?? "") }
private func dataLink(_ name: String) -> Bool { name.hasPrefix("USB") || name.hasPrefix("Thunderbolt") }
private func dataRate(_ links: [DiagnosticLinkReading]) -> Double? {
    links.filter { $0.active == true && dataLink($0.name) }.compactMap { positive($0.transmitGbps) }.max()
}
private func endpoint(_ event: DiagnosticEvent) -> String {
    if let portID = event.portID { return "port/" + portID }
    if let deviceID = event.deviceID { return "device/" + deviceID }
    return "system"
}
private func related(_ event: DiagnosticEvent, to trigger: DiagnosticEvent) -> Bool {
    if event.id == trigger.id { return true }
    if let port = trigger.portID, event.portID == port { return true }
    if let device = trigger.deviceID, event.deviceID == device { return true }
    if event.kind.hasPrefix("temperature.") || event.kind == "thermal.changed" { return true }
    return trigger.portID == nil && trigger.deviceID == nil && event.portID == nil && event.deviceID == nil
}
