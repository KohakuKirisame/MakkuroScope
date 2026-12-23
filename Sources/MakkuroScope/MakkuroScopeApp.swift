// SPDX-License-Identifier: AGPL-3.0-only

import AppKit
import SwiftUI
import ScopeCore

@main
@MainActor
final class MakkuroScopeApp: NSObject, NSApplicationDelegate {
    private let monitor = Monitor()
    private var window: NSWindow?
    private var statusItem: NSStatusItem?
    private let panel = NSPopover()
    private let preference = "menuBarOnly"

    static func main() {
        let app = NSApplication.shared
        let delegate = MakkuroScopeApp()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        installMainMenu()
        if UserDefaults.standard.bool(forKey: preference) {
            enterMenuBar()
        } else {
            showWindow()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if let button = statusItem?.button {
            if !panel.isShown { togglePanel(button) }
        } else if !hasVisibleWindows {
            showWindow()
        }
        return true
    }

    private func showWindow() {
        if let statusItem {
            // Finish closing before removing the button that anchors the popover.
            panel.animates = false
            panel.close()
            panel.contentViewController = nil
            NSStatusBar.system.removeStatusItem(statusItem)
            self.statusItem = nil
        }
        NSApp.setActivationPolicy(.regular)
        UserDefaults.standard.set(false, forKey: preference)
        if window == nil {
            let view = Dashboard(monitor: monitor, compact: false) { [weak self] in
                self?.enterMenuBar()
            }
            let window = NSWindow(contentViewController: NSHostingController(rootView: view))
            window.title = "MakkuroScope"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            window.isReleasedWhenClosed = false
            window.setContentSize(NSSize(width: 780, height: 660))
            window.center()
            window.setFrameAutosaveName("Overview")
            self.window = window
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
        monitor.refresh()
    }

    private func enterMenuBar() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "waveform.path.ecg", accessibilityDescription: "MakkuroScope")
        item.button?.toolTip = "MakkuroScope"
        item.button?.target = self
        item.button?.action = #selector(togglePanel(_:))
        statusItem = item
        panel.behavior = .transient
        panel.animates = true
        panel.contentViewController = NSHostingController(
            rootView: Dashboard(monitor: monitor, compact: true) { [weak self] in
                self?.showWindow()
            }
        )
        window?.orderOut(nil)
        NSApp.setActivationPolicy(.accessory)
        UserDefaults.standard.set(true, forKey: preference)
    }

    @objc private func togglePanel(_ sender: NSStatusBarButton) {
        if panel.isShown {
            panel.performClose(nil)
        } else {
            monitor.refresh()
            panel.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
            panel.contentViewController?.view.window?.makeKey()
        }
    }

    private func installMainMenu() {
        let main = NSMenu()
        let appMenu = NSMenu()
        let appItem = main.addItem(withTitle: "MakkuroScope", action: nil, keyEquivalent: "")
        main.setSubmenu(appMenu, for: appItem)
        appMenu.addItem(withTitle: "About MakkuroScope",
                        action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit MakkuroScope", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        let file = NSMenu(title: "File")
        let fileItem = main.addItem(withTitle: "File", action: nil, keyEquivalent: "")
        main.setSubmenu(file, for: fileItem)
        file.addItem(withTitle: "Refresh", action: #selector(refresh), keyEquivalent: "r").target = self
        file.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        NSApp.mainMenu = main
    }

    @objc private func refresh() { monitor.refresh() }
}

@Observable @MainActor
final class Monitor {
    private(set) var snapshot: Snapshot?
    private(set) var refreshing = false
    private(set) var copyLabel = "Copy JSON"

    func refresh() {
        guard !refreshing else { return }
        refreshing = true
        copyLabel = "Copy JSON"
        Task {
            snapshot = await Task.detached(priority: .userInitiated) { Snapshot.capture() }.value
            refreshing = false
        }
    }

    func copyJSON() {
        guard let snapshot else { return }
        do {
            let json = try snapshot.json()
            NSPasteboard.general.clearContents()
            copyLabel = NSPasteboard.general.setString(json, forType: .string) ? "Copied" : "Copy failed"
        } catch {
            copyLabel = "Encoding failed"
        }
    }
}
