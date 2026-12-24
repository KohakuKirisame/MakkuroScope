// SPDX-License-Identifier: AGPL-3.0-only

import Foundation

/// Checks the public stable release only in response to an explicit About action.
public enum ReleaseCheck {
    /// About, opt-in usage statistics and diagnostic previews use the same bundle value.
    public static let installedVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
    public static let releases = URL(string: "https://github.com/KohakuKirisame/MakkuroScope/releases/latest")!
    private static let endpoint = URL(string: "https://api.github.com/repos/KohakuKirisame/MakkuroScope/releases/latest")!

    private struct Release: Decodable {
        let tag_name: String
        let draft: Bool
        let prerelease: Bool
    }

    private static func components(_ value: String) throws -> [Int] {
        let fields = value.split(separator: ".", omittingEmptySubsequences: false)
        guard fields.count == 3 else { throw CommunityError.invalidResponse }
        return try fields.map { field in
            guard let number = Int(field), number >= 0, String(number) == field else {
                throw CommunityError.invalidResponse
            }
            return number
        }
    }

    static func newerVersion(current: String, data: Data) throws -> String? {
        let release = try JSONDecoder().decode(Release.self, from: data)
        guard !release.draft, !release.prerelease else { throw CommunityError.invalidResponse }
        let tag = release.tag_name
        let version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        let installed = try components(current)
        let latest = try components(version)
        return installed.lexicographicallyPrecedes(latest) ? version : nil
    }

    public static func check(current: String) async throws -> String? {
        var request = URLRequest(url: endpoint)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("MakkuroScope", forHTTPHeaderField: "User-Agent")
        return try newerVersion(current: current, data: await HikaridamaHTTP.send(request))
    }
}
