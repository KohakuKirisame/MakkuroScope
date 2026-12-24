// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import ScopeCore
import Sibyl

/// No capture, identifiers from the registry, readings, user labels or evidence
/// notes can be supplied to this endpoint. The token is unique to this release of macOS.
public struct InterfaceContribution: Codable, Equatable, Sendable {
    public let schema: Int
    public let probeSet: Int
    public let requestID: String
    public let model: String
    public let osVersion: String
    public let groups: [InterfaceCoverage]

    init?(machine: MachineContext, requestID: String, groups: [InterfaceCoverage]) {
        guard let model = machine.model, !groups.isEmpty else { return nil }
        self.schema = 1
        self.probeSet = 1
        self.requestID = requestID
        self.model = model
        self.osVersion = machine.osVersion
        self.groups = groups
        guard valid else { return nil }
    }

    var valid: Bool {
        schema == 1 && probeSet == 1 && (1...17).contains(groups.count)
        && Set(groups.map(\.family)).count == groups.count
        && requestID.range(of: #"\A[a-f0-9]{32}\z"#, options: .regularExpression) != nil
        && model.range(of: #"\A(Mac|MacBookPro|MacBookAir|Macmini|MacPro|iMac|iMacPro|MacBook)\d{1,2},\d{1,2}\z"#, options: .regularExpression) != nil
        && osVersion.range(of: #"\A[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}\z"#, options: .regularExpression) != nil
    }

    func encoded() throws -> Data {
        guard valid else { throw CommunityError.badRequest }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        let bytes = try encoder.encode(self)
        guard bytes.count <= 16_384 else { throw CommunityError.badRequest }
        return bytes
    }
}
