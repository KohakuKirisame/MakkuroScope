// SPDX-License-Identifier: AGPL-3.0-only

import AppKit
import ServiceManagement
import SwiftUI

// Keep a pending change alive if the menu bar popover closes during registration.
@MainActor @Observable
private final class LoginItem {
    static let shared = LoginItem()
    let bundled = Bundle.main.bundleURL.pathExtension == "app"
    private(set) var status: SMAppService.Status?
    private(set) var busy = false
    private(set) var failed = false
    private(set) var failureDetail: String?

    // macOS may return notFound for a newly built copy before the first
    // registration. Allow a user-initiated request without assuming success.
    var canChange: Bool {
        bundled && !busy && (status == .enabled || status == .notRegistered || status == .notFound)
    }

    func refresh() { update(nil) }

    func setEnabled(_ enabled: Bool) {
        guard canChange, enabled != (status == .enabled) else { return }
        update(enabled)
    }

    private func update(_ enabled: Bool?) {
        guard bundled, !busy else { return }
        busy = true
        Task {
            let (latest, error) = await Task.detached(priority: .userInitiated) { () -> (SMAppService.Status, String?) in
                let service = SMAppService.mainApp
                guard let enabled else { return (service.status, nil) }
                do {
                    if enabled {
                        try service.register()
                    } else {
                        try await service.unregister()
                    }
                } catch {
                    // A change in System Settings may have already achieved the requested state.
                    return (service.status, error.localizedDescription)
                }
                return (service.status, nil)
            }.value
            if let enabled {
                failed = latest != .requiresApproval && latest != (enabled ? .enabled : .notRegistered)
                failureDetail = failed ? error : nil
            } else if status != latest {
                failed = false
                failureDetail = nil
            }
            status = latest
            busy = false
        }
    }
}

struct LoginItemSettings: View {
    private let item = LoginItem.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Toggle(tr("Open at login"), isOn: Binding(
                    get: { item.status == .enabled }, set: item.setEnabled
                ))
                .font(.headline).toggleStyle(.switch).disabled(!item.canChange)
                if item.busy { ProgressView().controlSize(.small) }
            }
            Group {
                if !item.bundled {
                    Text(tr("Open MakkuroScope.app to change this setting."))
                } else if item.status == .requiresApproval {
                    Text(tr("Allow MakkuroScope in Login Items to open it at login."))
                } else if item.failed && item.status == .notFound {
                    Text(tr("macOS could not find the MakkuroScope login item.")).foregroundStyle(.orange)
                } else if item.failed {
                    Text(tr("macOS could not update the login item.")).foregroundStyle(.orange)
                } else {
                    Text(tr("When you log in, MakkuroScope opens in the last mode you used, window or menu bar."))
                }
            }
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let detail = item.failureDetail {
                Text(verbatim: detail).font(.caption).foregroundStyle(.secondary)
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            if item.status == .requiresApproval || item.status == .notFound || item.failed {
                Button(tr("Open Login Items…")) { SMAppService.openSystemSettingsLoginItems() }
            }
        }
        .onAppear { item.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            item.refresh()
        }
    }
}
