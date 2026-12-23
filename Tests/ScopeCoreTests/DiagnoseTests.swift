// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import Testing
import Hikaridama
import ScopeCore
import Homura
import GriefSeed

private let diagnoseContext = MachineContext(model: "Mac16,1", chip: "Apple M4 Pro", osVersion: "15.2.0", build: "24C101")
private let diagnoseTime = Date(timeIntervalSince1970: 1_800_000_000)
private func diagnoseFinding(category: String = "power") -> Diagnosis {
    .init(time: diagnoseTime, category: category, title: "/Users/private/person", cause: "serial:secret",
          confidence: "Medium", evidence: ["192.0.2.1", "private-network", UUID().uuidString], advice: "free text",
          portID: "/Users/private/port", deviceID: "unique-device-route")
}
private func diagnoseFixture(frames: [HistoryFrame] = [], context: MachineContext? = diagnoseContext) -> RecordingSlice {
    .init(session: .init(id: UUID(), name: "sensitive session name", startedAt: diagnoseTime, endedAt: diagnoseTime,
                        lastSampleAt: diagnoseTime, frameCount: frames.count, context: context),
          frames: frames, events: [], diagnoses: [diagnoseFinding()])
}

@Test func diagnoseWhitelistExcludesFreeTextIdentifiersAndUnknownFields() throws {
    let injected = HistoryFrame(time: diagnoseTime, thermalState: "private-host", powerSource: "free text", readings: [
        .init(id: "cpu", name: "private-host", unit: "%", value: 0),
        .init(id: "network.in", name: "192.0.2.1", unit: "B/s", value: 400),
        .init(id: "serial-secret", name: "/Users/private", unit: "W", value: 50),
    ])
    let report = try DiagnoseBuilder.session(diagnoseFixture(frames: [injected]), sharingContext: diagnoseContext, appVersion: "0.1.0")
    let json = String(decoding: try report.encoded(), as: UTF8.self)
    for privateValue in ["private", "serial", "192.0.2.1", "free text", "unique-device-route", "network.in", "title", "cause", "advice", "evidence"] {
        #expect(!json.contains(privateValue))
    }
    #expect(report.metrics.count == 1)
    #expect(report.metrics.first?.min == 0)
    #expect(report.metrics.first?.samples == 1)
    #expect(report.environmentSource == .recorded)
    #expect(!report.contribute)
}

@Test func diagnoseOldSessionLabelsSharingEnvironmentAndKeepsUnknownValuesAbsent() throws {
    let invalid = MachineContext(model: "/Users/private", chip: "serial-123", osVersion: "15.2.0", build: "192.0.2.1")
    let report = try DiagnoseBuilder.session(diagnoseFixture(context: nil), sharingContext: invalid, appVersion: "0.1.0")
    #expect(report.environmentSource == .sharing)
    #expect(report.model == nil && report.chip == nil && report.build == nil)
    let saved = try DiagnoseBuilder.session(diagnoseFixture(), sharingContext: invalid, appVersion: "0.1.0")
    #expect(saved.model == diagnoseContext.model)
    #expect(saved.osVersion == diagnoseContext.osVersion)
    #expect(saved.build == diagnoseContext.build)
}

@Test func diagnoseOnlySharesRelatedKnownEventsAndNearbyFrames() throws {
    let related = DiagnosticEvent(time: diagnoseTime, kind: "power.voltage", title: "private", detail: "private")
    let unknown = DiagnosticEvent(time: diagnoseTime, kind: "marker", title: "private", detail: "private")
    let finding = Diagnosis(time: diagnoseTime, category: "power", title: "private", cause: "private", confidence: "Low",
        evidence: [], advice: "private", eventIDs: [related.id, unknown.id])
    let frames = [-61.0, 0, 60, 61].map { seconds in
        HistoryFrame(time: diagnoseTime.addingTimeInterval(seconds), readings: [.init(id: "cpu", name: "private", unit: "%", value: seconds == 0 ? 0 : 20)])
    }
    let report = try DiagnoseBuilder.diagnosis(finding, events: [related, unknown], context: diagnoseContext,
                                               appVersion: "0.1.0", frames: frames)
    #expect(report.events.count == 1 && report.events.first?.code == .voltage)
    #expect(report.sampleCount == 2)
    #expect(report.metrics.first?.samples == 2)
    #expect(report.metrics.first?.min == 0)
}

@Test func diagnoseRejectsUnsafeVersionAndWireMutation() throws {
    #expect(throws: DiagnoseError.self) {
        try DiagnoseBuilder.diagnosis(diagnoseFinding(), events: [], context: diagnoseContext, appVersion: "0.1.0\nprivate")
    }
    let report = try DiagnoseBuilder.diagnosis(diagnoseFinding(), events: [], context: diagnoseContext, appVersion: "0.1.0")
    var dictionary = try #require(JSONSerialization.jsonObject(with: report.encoded()) as? [String: Any])
    dictionary["model"] = "/Users/private/person"
    let altered = try JSONDecoder().decode(DiagnoseReport.self, from: JSONSerialization.data(withJSONObject: dictionary))
    #expect(throws: DiagnoseError.self) { try altered.encoded() }
    #expect(throws: DiagnoseError.self) {
        try DiagnoseBuilder.diagnosis(diagnoseFinding(category: "custom private text"), events: [],
                                      context: diagnoseContext, appVersion: "0.1.0")
    }
}

private actor DiagnoseFakeTransport: DiagnoseTransport {
    nonisolated let endpoint: URL? = URL(string: "https://diagnose.invalid")
    struct Request: Sendable { let method: String; let path: String; let body: Data? }
    private(set) var requests: [Request] = []
    var hold: Bool
    init(hold: Bool = false) { self.hold = hold }
    func request(_ method: String, path: String, body: Data?, bearer: String?) async throws -> Data {
        requests.append(.init(method: method, path: path, body: body))
        if hold { try await Task.sleep(for: .seconds(60)) }
        if method == "DELETE" { return Data() }
        let id = String(path.split(separator: "/")[2])
        let date = ISO8601DateFormatter().string(from: .now.addingTimeInterval(path.hasSuffix("/link") ? 3600 : 90 * 86400))
        if path.hasSuffix("/link") {
            return try JSONSerialization.data(withJSONObject: ["url": "https://diagnose.invalid/share#" + id + "." + String(repeating: "a", count: 64), "expiresAt": date])
        }
        return try JSONSerialization.data(withJSONObject: ["id": id, "expiresAt": date])
    }
}

private final class DiagnoseFakeCredentials: DiagnoseCredentialStore, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: String] = [:]
    func save(_ credential: String, reportID: String) throws { lock.withLock { values[reportID] = credential } }
    func credential(reportID: String) throws -> String {
        try lock.withLock {
            guard let value = values[reportID] else { throw DiagnoseError.credentialsUnavailable }
            return value
        }
    }
    func remove(reportID: String) throws { _ = lock.withLock { values.removeValue(forKey: reportID) } }
    var count: Int { lock.withLock { values.count } }
}

@MainActor private func finishDiagnose(_ manager: DiagnoseManager) async {
    while manager.busy { await Task.yield() }
}

@Test @MainActor func diagnoseConsentIsOneUseAndIndependentFromCommunityContribution() async throws {
    let suite = "MakkuroScope.DiagnoseTest." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let transport = DiagnoseFakeTransport(), credentials = DiagnoseFakeCredentials()
    let manager = DiagnoseManager(transport: transport, credentials: credentials, defaults: defaults)
    let report = try DiagnoseBuilder.diagnosis(diagnoseFinding(), events: [], context: diagnoseContext, appVersion: "0.1.0")
    try manager.prepare(report)
    manager.send()
    #expect(await transport.requests.isEmpty)
    #expect(credentials.count == 0)
    manager.setAuthorization(true)
    try manager.setContribution(true)
    #expect(!manager.authorized)
    manager.send()
    #expect(await transport.requests.isEmpty)
    manager.setAuthorization(true)
    manager.send()
    await finishDiagnose(manager)
    #expect(manager.reports.count == 1 && manager.reports.first?.state == .uploaded)
    #expect(!manager.authorized && manager.draft == nil)
    let calls = await transport.requests
    #expect(calls.count == 1 && calls[0].path.hasPrefix("/v1/reports/"))
    let sent = try JSONDecoder().decode(DiagnoseReport.self, from: #require(calls[0].body))
    #expect(sent.contribute)
    let id = try #require(manager.reports.first?.id)
    #expect(id.count == 32 && credentials.count == 1)
    let token = try credentials.credential(reportID: id)
    let catalog = String(decoding: try #require(defaults.data(forKey: "hikaridama.diagnose.reports.v1")), as: UTF8.self)
    let credentialExcluded = !catalog.contains(token)
    #expect(credentialExcluded)
    manager.createLink(for: id, hours: 1)
    await finishDiagnose(manager)
    #expect(manager.shareLinks[id] != nil)
    manager.revokeLink(for: id)
    await finishDiagnose(manager)
    #expect(manager.shareLinks[id] == nil && manager.reports.first?.linkExpiresAt == nil)
    manager.deleteReport(id)
    await finishDiagnose(manager)
    #expect(manager.reports.isEmpty && credentials.count == 0)
    #expect(await transport.requests.allSatisfy { $0.path.hasPrefix("/v1/reports/") })
}

@Test @MainActor func diagnoseCancelRetainsManagementAndNeverAutomaticallyRetries() async throws {
    let suite = "MakkuroScope.DiagnoseCancelTest." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let transport = DiagnoseFakeTransport(hold: true), credentials = DiagnoseFakeCredentials()
    let manager = DiagnoseManager(transport: transport, credentials: credentials, defaults: defaults)
    try manager.prepare(DiagnoseBuilder.diagnosis(diagnoseFinding(), events: [], context: diagnoseContext, appVersion: "0.1.0"))
    manager.setAuthorization(true)
    manager.send()
    while await transport.requests.isEmpty { await Task.yield() }
    manager.cancel()
    await finishDiagnose(manager)
    #expect(manager.reports.count == 1 && manager.reports.first?.state == .unconfirmed)
    #expect(credentials.count == 1 && !manager.authorized)
    let restored = DiagnoseManager(transport: transport, credentials: credentials, defaults: defaults)
    #expect(restored.reports.count == 1 && restored.reports.first?.id == manager.reports.first?.id)
    #expect(await transport.requests.count == 1)
}
