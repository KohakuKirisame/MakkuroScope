// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import Testing
import ScopeCore
@testable import Sibyl
@testable import Hikaridama

private actor SurveyMock {
    var payloads: [Data] = []
    func receive(_ data: Data) { payloads.append(data) }
}

@MainActor private func settle(_ model: InterfaceSharingModel) async throws {
    for _ in 0..<200 where model.busy { try await Task.sleep(for: .milliseconds(5)) }
    #expect(!model.busy)
}

@Test @MainActor func interfaceSharingRequiresConsentAndCountsAnOSVersionOnce() async throws {
    let suite = "MakkuroScope.Tests." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let sink = SurveyMock()
    let item = try #require(InterfaceCoverage(family: "IOPort", keys: ["2","6","11","89"]))
    func model(_ version: String) -> InterfaceSharingModel {
        .init(defaults: defaults, machine: .init(model: "Mac16,1", chip: "omitted", osVersion: version, build: "omitted"),
              configured: true, scan: { [item] }, send: { await sink.receive($0) })
    }
    let first = model("15.9.0")
    first.observe()
    #expect(!first.enabled && !first.busy)
    first.showPreview()
    try await settle(first)
    let preview = try #require(first.preview)
    #expect(!preview.contains("omitted"))
    #expect(await sink.payloads.isEmpty)
    first.sendOnce()
    try await settle(first)
    #expect(first.accepted && !first.enabled)
    #expect(await sink.payloads == [Data(preview.utf8)])
    first.setEnabled(true)
    let relaunched = model("15.9.0")
    relaunched.observe()
    #expect(relaunched.accepted && !relaunched.busy && relaunched.enabled)
    let next = model("15.10.0")
    next.observe()
    try await settle(next)
    #expect(next.accepted)
    let data = await sink.payloads
    #expect(data.count == 2)
    let sent = try data.map { try JSONDecoder().decode(InterfaceContribution.self, from: $0) }
    #expect(Set(sent.map(\.requestID)).count == 2)
    next.setEnabled(false)
    let disabled = model("15.11.0")
    disabled.observe()
    #expect(!disabled.enabled && !disabled.busy)
}

@Test func interfaceDiscoveryKeepsCCProbesBeyondTheLivePortReadings() throws {
    let service = "IOPortTransportStateCC"
    let keys = ["Active", "LaneCount", "MaxLaneCount", "Specification Revision"]
    let defaults = InterfaceExplorer.defaultProbes.filter { $0.service == service }
    #expect(Set(keys).isSubset(of: Set(defaults.map(\.key))))
    let coverage = try #require(InterfaceCoverage(family: service, keys: keys))
    #expect(coverage.keys == keys.sorted())
    #expect(InterfaceCoverage(family: service, keys: ["Vendor ID (SOP1)"]) == nil)
}

@Test func interfaceCoverageOmitsUnapprovedNamesAndValues() {
    #expect(InterfaceCoverage(family: "AppleSDXCSlot", keys: ["Card Present"]) != nil)
    #expect(InterfaceCoverage(family: "IOPort", keys: ["en0"]) == nil)
    #expect(InterfaceCoverage(family: "IOPort", keys: ["256"]) == nil)
    #expect(InterfaceCoverage(family: "IOPortFeature", keys: ["3","3"]) == nil)
    #expect(InterfaceCoverage(family: "IOAccessoryManager", keys: ["Serial Number"]) == nil)
    #expect(InterfaceCoverage(family: "Unknown", keys: ["Device Name"]) == nil)
}
