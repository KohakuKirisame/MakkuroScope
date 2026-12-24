// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import Observation
import Security

public protocol DiagnoseTransport: Sendable {
    var endpoint: URL? { get }
    func request(_ method: String, path: String, body: Data?, bearer: String?) async throws -> Data
}

extension CommunityClient: DiagnoseTransport {}

public protocol DiagnoseCredentialStore: Sendable {
    func save(_ credential: String, reportID: String) throws
    func credential(reportID: String) throws -> String
    func remove(reportID: String) throws
}

/// No credential is stored in preferences, reports, error text, or diagnostic logs.
public struct DiagnoseKeychain: DiagnoseCredentialStore {
    private let service = "MakkuroScope.Hikaridama.Diagnose"
    public init() {}
    private func query(_ id: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
         kSecAttrAccount as String: id, kSecAttrSynchronizable as String: false]
    }
    public func save(_ credential: String, reportID: String) throws {
        var attributes = query(reportID)
        attributes[kSecValueData as String] = Data(credential.utf8)
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let result = SecItemAdd(attributes as CFDictionary, nil)
        guard result == errSecSuccess else { throw DiagnoseError.keychain(result) }
    }
    public func credential(reportID: String) throws -> String {
        var attributes = query(reportID)
        attributes[kSecReturnData as String] = true
        attributes[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let result = SecItemCopyMatching(attributes as CFDictionary, &item)
        guard result == errSecSuccess else { throw DiagnoseError.keychain(result) }
        guard let data = item as? Data, let value = String(data: data, encoding: .utf8),
              isHex(value, count: 64) else { throw DiagnoseError.credentialsUnavailable }
        return value
    }
    public func remove(reportID: String) throws {
        let result = SecItemDelete(query(reportID) as CFDictionary)
        guard result == errSecSuccess || result == errSecItemNotFound else { throw DiagnoseError.keychain(result) }
    }
}

public struct ManagedDiagnoseReport: Codable, Sendable, Identifiable {
    public enum State: String, Codable, Sendable { case unconfirmed, uploaded, deleted }
    public let id: String
    public let createdAt: Date
    public let source: DiagnoseReport.Source
    public let contribute: Bool
    public var state: State
    public var expiresAt: Date?
    public var linkExpiresAt: Date?
}

/// Owns Diagnose consent and management. It has no reference to the usage-statistics client.
@MainActor @Observable
public final class DiagnoseManager {
    public static let shared = DiagnoseManager()
    public private(set) var draft: DiagnoseReport?
    public private(set) var preview: String?
    public private(set) var byteCount = 0
    public private(set) var reports: [ManagedDiagnoseReport] = []
    public private(set) var shareLinks: [String: URL] = [:]
    public private(set) var busy = false
    public private(set) var operationReportID: String?
    public private(set) var message: String?
    public private(set) var error: String?
    public private(set) var authorized = false
    public var isConfigured: Bool { transport.endpoint != nil }
    public var serviceHost: String? { transport.endpoint?.host }

    @ObservationIgnored private let transport: any DiagnoseTransport
    @ObservationIgnored private let credentials: any DiagnoseCredentialStore
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let catalogKey = "hikaridama.diagnose.reports.v1"
    @ObservationIgnored private var task: Task<Void, Never>?

    public init(transport: any DiagnoseTransport = CommunityClient(),
                credentials: any DiagnoseCredentialStore = DiagnoseKeychain(), defaults: UserDefaults = .standard) {
        self.transport = transport
        self.credentials = credentials
        self.defaults = defaults
        if let data = defaults.data(forKey: catalogKey),
           let stored = try? JSONDecoder().decode([ManagedDiagnoseReport].self, from: data) {
            reports = stored.filter { isHex($0.id, count: 32) }
        }
    }

    /// Preparation is local. Changing any preview field invalidates its one-use authorization.
    public func prepare(_ report: DiagnoseReport) throws {
        guard !busy else { return }
        let data = try report.encoded()
        draft = report
        preview = String(decoding: data, as: UTF8.self)
        byteCount = data.count
        authorized = false
        message = nil
        error = nil
    }

    public func setContribution(_ enabled: Bool) throws {
        guard var report = draft, !busy else { return }
        report.contribute = enabled
        try prepare(report)
    }
    public func setAuthorization(_ enabled: Bool) { authorized = enabled && draft != nil && !busy }
    public func discard() {
        guard !busy else { return }
        draft = nil; preview = nil; byteCount = 0; authorized = false
    }

    public func send() {
        guard !busy, authorized, let report = draft, isConfigured else { return }
        authorized = false
        busy = true
        error = nil
        message = nil
        task = Task { [self] in
            defer { busy = false; operationReportID = nil; task = nil }
            do {
                let payload = try report.encoded()
                let id = try randomHex(bytes: 16), token = try randomHex(bytes: 32)
                try credentials.save(token, reportID: id)
                reports.insert(.init(id: id, createdAt: .now, source: report.source, contribute: report.contribute,
                                     state: .unconfirmed, expiresAt: nil, linkExpiresAt: nil), at: 0)
                do { try persist() }
                catch { try? credentials.remove(reportID: id); reports.removeAll { $0.id == id }; throw error }
                operationReportID = id
                try Task.checkCancellation()
                let data = try await transport.request("PUT", path: "/v1/reports/" + id, body: payload, bearer: token)
                let receipt = try JSONDecoder().decode(Receipt.self, from: data)
                guard receipt.id == id, let expires = parseDate(receipt.expiresAt), expires > .now else {
                    throw DiagnoseError.invalidResponse
                }
                if let index = reports.firstIndex(where: { $0.id == id }) {
                    reports[index].state = .uploaded
                    reports[index].expiresAt = expires
                }
                try persist()
                draft = nil; preview = nil; byteCount = 0
                message = "Report sent. Its management credential is saved in this Mac’s Keychain."
            } catch {
                self.error = safeMessage(error)
                if operationReportID != nil {
                    message = "Delivery is unconfirmed. Keep this report entry to manage or delete any received data."
                }
            }
        }
    }

    public func cancel() {
        guard busy else { discard(); return }
        task?.cancel()
    }

    public func createLink(for id: String, hours: Int) {
        guard (1...168).contains(hours) else { return }
        perform(id: id) { [self] token in
            let body = try JSONEncoder().encode(LinkRequest(hours: hours))
            let data = try await transport.request("PUT", path: "/v1/reports/" + id + "/link", body: body, bearer: token)
            let receipt = try JSONDecoder().decode(LinkReceipt.self, from: data)
            guard let url = URL(string: receipt.url), let endpoint = transport.endpoint,
                  url.scheme == "https", url.host == endpoint.host, url.port == endpoint.port,
                  url.user == nil, url.password == nil, url.path == "/share", url.query == nil,
                  let fragment = url.fragment, fragment.hasPrefix(id + "."),
                  isHex(String(fragment.dropFirst(id.count + 1)), count: 64),
                  let expires = parseDate(receipt.expiresAt), expires > .now,
                  expires.timeIntervalSinceNow <= Double(hours * 3600 + 300) else {
                throw DiagnoseError.invalidResponse
            }
            shareLinks[id] = url
            if let index = reports.firstIndex(where: { $0.id == id }) { reports[index].linkExpiresAt = expires }
            try persist()
            message = "Share link created. It shows only protocol names, cable types and finding categories."
        }
    }

    public func revokeLink(for id: String) {
        perform(id: id) { [self] token in
            _ = try await transport.request("DELETE", path: "/v1/reports/" + id + "/link", body: nil, bearer: token)
            shareLinks[id] = nil
            if let index = reports.firstIndex(where: { $0.id == id }) { reports[index].linkExpiresAt = nil }
            try persist()
            message = "Share link revoked."
        }
    }

    public func deleteReport(_ id: String) {
        perform(id: id) { [self] token in
            _ = try await transport.request("DELETE", path: "/v1/reports/" + id, body: nil, bearer: token)
            // Persist the confirmed deletion before removing its key. A Keychain failure is recoverable.
            if let index = reports.firstIndex(where: { $0.id == id }) {
                reports[index].state = .deleted
                reports[index].linkExpiresAt = nil
            }
            shareLinks[id] = nil
            try persist()
            try credentials.remove(reportID: id)
            reports.removeAll { $0.id == id }
            try persist()
            message = "Report and share link deleted."
        }
    }

    public func clearDeletedEntry(_ id: String) {
        guard !busy, reports.contains(where: { $0.id == id && $0.state == .deleted }) else { return }
        do {
            try credentials.remove(reportID: id)
            reports.removeAll { $0.id == id }
            try persist()
        } catch { self.error = safeMessage(error) }
    }

    private func perform(id: String, action: @escaping @MainActor (String) async throws -> Void) {
        guard !busy, isHex(id, count: 32), reports.contains(where: { $0.id == id }), isConfigured else { return }
        busy = true; error = nil; message = nil; operationReportID = id
        task = Task { [self] in
            defer { busy = false; operationReportID = nil; task = nil }
            do {
                let token = try credentials.credential(reportID: id)
                try Task.checkCancellation()
                try await action(token)
            } catch { self.error = safeMessage(error) }
        }
    }

    private func persist() throws { defaults.set(try JSONEncoder().encode(reports), forKey: catalogKey) }
    private struct Receipt: Decodable { let id: String; let expiresAt: String }
    private struct LinkRequest: Encodable { let hours: Int }
    private struct LinkReceipt: Decodable { let url: String; let expiresAt: String }
}

private func safeMessage(_ error: Error) -> String {
    if error is CancellationError || (error as? URLError)?.code == .cancelled { return "Request cancelled." }
    if let error = error as? DiagnoseError { return error.localizedDescription }
    if let error = error as? CommunityError { return error.localizedDescription }
    // Transport errors may contain URLs or server text. Show a fixed message at this boundary.
    return "The request could not be completed. Check the service connection and try the report’s management actions."
}
private func isHex(_ value: String, count: Int) -> Bool {
    value.utf8.count == count && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
}
private func randomHex(bytes: Int) throws -> String {
    var values = [UInt8](repeating: 0, count: bytes)
    let status = SecRandomCopyBytes(kSecRandomDefault, values.count, &values)
    guard status == errSecSuccess else { throw DiagnoseError.keychain(status) }
    return values.map { String(format: "%02x", $0) }.joined()
}
private func parseDate(_ value: String) -> Date? { ISO8601DateFormatter().date(from: value) }
