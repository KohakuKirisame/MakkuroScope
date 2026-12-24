// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import Observation
import ScopeCore
import Sibyl

/// Separate consent and receipt from the daily usage ledger and private diagnoses.
/// On opt-out discard the pending report. A receipt can only identify a retry
/// for this probe set, model and macOS version.
@MainActor @Observable
public final class InterfaceSharingModel {
    private struct State: Codable {
        var enabled = false
        let scope: String
        var token = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        var accepted = false
        var retryAt: Date?
        var pending: InterfaceContribution?
    }
    private static let key = "interfaceSharing.probeSet1"
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let machine: MachineContext
    @ObservationIgnored private let scan: @Sendable () -> [InterfaceCoverage]
    @ObservationIgnored private let send: @Sendable (Data) async throws -> Void
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var stopped = false
    private var state: State
    public let configured: Bool
    public private(set) var busy = false
    public private(set) var issue: String?
    public private(set) var preview: String?
    @ObservationIgnored private var prepared: InterfaceContribution?

    public convenience init() {
        let client = CommunityClient()
        self.init(defaults: .standard, machine: .current, configured: client.endpoint != nil, scan: InterfaceCoverage.scan) { data in
            struct Response: Decodable { let accepted: Bool }
            let response = try await client.request("POST", path: "/v2/interfaces", body: data)
            guard try JSONDecoder().decode(Response.self, from: response).accepted else { throw CommunityError.invalidResponse }
        }
    }

    init(defaults: UserDefaults, machine: MachineContext, configured: Bool,
         scan: @escaping @Sendable () -> [InterfaceCoverage], send: @escaping @Sendable (Data) async throws -> Void) {
        self.defaults = defaults
        self.machine = machine
        self.configured = configured
        self.scan = scan
        self.send = send
        let scope = (machine.model ?? "") + "/" + machine.osVersion
        let saved = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(State.self, from: $0) }
        if let saved, saved.scope == scope {
            state = saved
        } else {
            state = State(enabled: saved?.enabled == true, scope: scope)
        }
    }

    public var enabled: Bool { state.enabled }
    public var accepted: Bool { state.accepted }

    public func setEnabled(_ enabled: Bool) {
        guard !stopped else { return }
        cancel()
        state.enabled = enabled
        issue = nil
        state.retryAt = nil
        if !enabled {
            state.pending = nil
            prepared = nil
            preview = nil
        }
        persist()
        observe()
    }

    /// Called by the sampler. No registry or network work is performed until
    /// the opt-in is active. The first run after an OS update opens a new scope.
    public func observe(at now: Date = .now) {
        guard enabled, configured, !accepted, !busy, !stopped, (state.retryAt ?? .distantPast) <= now else { return }
        start(submit: true)
    }

    public func sendOnce() { start(submit: true) }
    public func showPreview() { start(submit: false) }

    private func start(submit: Bool) {
        guard !stopped, !busy, !accepted, !submit || configured else { return }
        let ticket = generation
        let token = state.token
        let cached = state.pending ?? prepared
        busy = true
        issue = nil
        task = Task { [weak self, machine, scan, send] in
            let report: InterfaceContribution?
            if let cached { report = cached }
            else {
                report = await Task.detached(priority: .utility) {
                    InterfaceContribution(machine: machine, requestID: token, groups: scan())
                }.value
            }
            guard let self, self.generation == ticket, !Task.isCancelled else { return }
            defer {
                if self.generation == ticket { self.busy = false; self.task = nil }
            }
            guard let report, report.requestID == token, report.osVersion == machine.osVersion,
                  report.model == machine.model, let bytes = try? report.encoded() else {
                self.issue = "No eligible hardware interfaces were found."
                if submit && self.enabled { self.scheduleRetry() }
                return
            }
            if !submit {
                self.prepared = report
                self.preview = String(decoding: bytes, as: UTF8.self)
                return
            }
            if self.enabled { self.state.pending = report }
            self.persist()
            do {
                try await send(bytes)
                guard self.generation == ticket, !Task.isCancelled else { return }
                self.state.accepted = true
                self.state.pending = nil
                self.state.retryAt = nil
                self.prepared = nil
                self.preview = nil
                self.persist()
            } catch {
                guard self.generation == ticket, !Task.isCancelled else { return }
                self.issue = self.enabled ? "Upload not confirmed. MakkuroScope will retry automatically." :
                    "Upload not confirmed. Send again to retry."
                if self.enabled { self.scheduleRetry() }
            }
        }
    }

    private func scheduleRetry() {
        state.retryAt = Date.now.addingTimeInterval(3600)
        persist()
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(state) { defaults.set(data, forKey: Self.key) }
    }

    private func cancel() {
        generation += 1
        task?.cancel()
        task = nil
        busy = false
    }

    public func shutdown() {
        stopped = true
        cancel()
    }
}
