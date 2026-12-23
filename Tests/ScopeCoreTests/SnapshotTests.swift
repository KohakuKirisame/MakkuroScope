// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import Testing
@testable import Calcifer
import Susuwatari

@Test func batteryCapacity() {
    #expect(Power.percentage(current: 0, maximum: 100) == 0)
    #expect(Power.percentage(current: 3, maximum: 4) == 75)
    #expect(Power.percentage(current: nil, maximum: 100) == nil)
    #expect(Power.percentage(current: 1, maximum: 0) == nil)
}

@Test func missingAndEmptyReadings() throws {
    let port = Susuwatari.Port(kind: .usbC, number: 1, connected: nil, activeTransports: [],
                    connectionCount: 0, overcurrentCount: nil)
    let encoded = try JSONEncoder().encode(port)
    let row = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
    #expect(row["connected"] == nil)
    #expect(row["overcurrentCount"] == nil)
    #expect(row["connectionCount"] as? Int == 0)
    #expect(row["activeTransports"] as? [String] == [])
}
