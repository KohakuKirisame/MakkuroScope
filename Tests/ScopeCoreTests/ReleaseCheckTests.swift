// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import Testing
@testable import Hikaridama

private func release(_ tag: String, draft: Bool = false, prerelease: Bool = false) throws -> Data {
    try JSONSerialization.data(withJSONObject: [
        "tag_name": tag, "draft": draft, "prerelease": prerelease,
        "html_url": "https://example.invalid/ignore"
    ])
}

@Test func releaseCheckComparesNumericVersionsAndKeepsTheOfficialDownloadURL() throws {
    for (current, tag, newer) in [
        ("1.0.0", "v1.0.1", "1.0.1"), ("1.0.1", "v1.0.1", nil),
        ("1.0.1", "v1.0.0", nil), ("1.9.9", "1.10.0", "1.10.0"),
        ("1.10.0", "v1.9.9", nil), ("1.99.0", "v2.0.0", "2.0.0")
    ] {
        #expect(try ReleaseCheck.newerVersion(current: current, data: release(tag)) == newer)
    }
    #expect(ReleaseCheck.releases.absoluteString == "https://github.com/KohakuKirisame/MakkuroScope/releases/latest")
}

@Test func releaseCheckRejectsNonStableAndMalformedResults() throws {
    for data in try [release("v1.1.0", draft: true), release("v1.1.0", prerelease: true),
                     release("v1.1.0-rc.2"), release("v1..0"), release("v1.1"), release("v2.0.0/other"),
                     release("v1.-1.2"), Data("{}".utf8)] {
        #expect(throws: (any Error).self) { try ReleaseCheck.newerVersion(current: "1.0.1", data: data) }
    }
}
