// SPDX-License-Identifier: AGPL-3.0-only

import Foundation

private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

public enum CommunityError: Error, LocalizedError, Sendable {
    case unconfigured, badRequest, invalidResponse, rejected(Int)
    public var errorDescription: String? {
        switch self {
        case .unconfigured: "Community service is not configured in this build."
        case .badRequest: "Unsupported community request."
        case .invalidResponse: "Invalid response from the community service."
        case .rejected(429): "Rate limit reached. Try again in a minute."
        case .rejected(let status): "Community service returned HTTP \(status)."
        }
    }
}

public struct CommunityClient: Sendable {
    public let endpoint: URL?

    public init() {
        guard let value = Bundle.main.object(forInfoDictionaryKey: "CommunityEndpoint") as? String,
              let url = URL(string: value), url.scheme == "https", url.host != nil, url.user == nil,
              url.password == nil, url.port == nil, url.path.isEmpty, url.query == nil, url.fragment == nil else {
            endpoint = nil
            return
        }
        endpoint = url
    }

    /// One ephemeral connection per explicit operation. No redirects, cookies, URL cache or credentials.
    public func request(_ method: String, path: String, body: Data? = nil, bearer: String? = nil) async throws -> Data {
        guard let endpoint else { throw CommunityError.unconfigured }
        let allowed = path.hasPrefix("/v1/") || (method == "GET" && path == "/v3/statistics")
            || (method == "POST" && ["/v2/usage", "/v2/interfaces", "/v3/usage", "/v3/usage/status", "/v3/usage/version"].contains(path))
        guard allowed, !path.contains(".."), !path.contains("#"),
              let url = URL(string: path, relativeTo: endpoint)?.absoluteURL, url.host == endpoint.host,
              url.scheme == endpoint.scheme, url.port == nil, (body?.count ?? 0) <= 32_768,
              ["GET", "POST", "PUT", "DELETE"].contains(method) else { throw CommunityError.badRequest }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("MakkuroScope", forHTTPHeaderField: "User-Agent")
        if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        if let bearer { request.setValue("Bearer " + bearer, forHTTPHeaderField: "Authorization") }
        return try await HikaridamaHTTP.send(request)
    }
}

/// Shared transport rules. The community and release clients construct independent requests.
enum HikaridamaHTTP {
    static func send(_ request: URLRequest) async throws -> Data {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 35
        let session = URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        try Task.checkCancellation()
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else { throw CommunityError.invalidResponse }
        guard (200...299).contains(http.statusCode) else { throw CommunityError.rejected(http.statusCode) }
        var data = Data()
        for try await byte in bytes {
            guard data.count < 2_097_152 else { throw CommunityError.invalidResponse }
            data.append(byte)
        }
        try Task.checkCancellation()
        return data
    }
}
