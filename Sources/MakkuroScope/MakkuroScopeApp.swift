// SPDX-License-Identifier: AGPL-3.0-only

import AppKit
import UserNotifications
import SwiftUI
import ScopeCore

@main
@MainActor
final class MakkuroScopeApp: NSObject, NSApplicationDelegate, NSWindowDelegate, NSPopoverDelegate {
    private let monitor = Monitor()
    private lazy var desktopPet = DesktopPetController(monitor: monitor) { [weak self] in
        self?.monitor.settingsPane = .pet
        self?.settings()
        NSApp.activate()
    }
    private lazy var events = HardwareEvents(monitor: monitor)
    private var setupWindow: NSWindow?
    private var window: NSWindow?
    private var statusItem: NSStatusItem?
    private let panel = NSPopover()
    private var appearanceObservation: NSKeyValueObservation?
    private let notifications = ForegroundNotifications()
    private enum Termination { case idle, cleaning, ready }
    private var termination = Termination.idle
    private let preference = "menuBarOnly"

    static func main() {
        let app = NSApplication.shared
        let delegate = MakkuroScopeApp()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Presentation.shared.applyAppearance()
        NotificationCenter.default.addObserver(self, selector: #selector(systemLanguageChanged),
                                               name: NSLocale.currentLocaleDidChangeNotification, object: nil)
        // A visible status-item popover can retain the appearance of its anchor.
        // Keep it in sync with both the app preference and live macOS changes.
        appearanceObservation = NSApp.observe(\.effectiveAppearance, options: [.initial, .new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                self?.panel.appearance = NSApp.effectiveAppearance
            }
        }
        Presentation.shared.preferencesChanged = { [weak self] in
            self?.installMainMenu()
            self?.updateStatus()
        }
        installMainMenu()
        if Bundle.main.bundleURL.pathExtension == "app" {
            UNUserNotificationCenter.current().delegate = notifications
        }
        let menuBar = UserDefaults.standard.bool(forKey: preference)
        if FirstRunView.completed {
            startMonitoring(menuBar: menuBar)
        } else {
            showSetup(menuBar: menuBar)
        }
    }

    private func showSetup(menuBar: Bool) {
        NSApp.setActivationPolicy(.regular)
        let view = FirstRunView(monitor: monitor, menuBar: menuBar) { [weak self] selectedMode in
            guard let self, let setup = self.setupWindow else { return }
            UserDefaults.standard.set(selectedMode, forKey: self.preference)
            FirstRunView.completed = true
            setup.delegate = nil
            self.setupWindow = nil
            setup.close()
            self.startMonitoring(menuBar: selectedMode)
        }
        let setup = NSWindow(contentViewController: NSHostingController(rootView: view))
        setup.title = "MakkuroScope"
        setup.styleMask = [.titled, .closable]
        setup.isReleasedWhenClosed = false
        setup.delegate = self
        setup.center()
        setupWindow = setup
        setup.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    private func startMonitoring(menuBar: Bool) {
        DriveTestModel.shared.onTestCompleted = { [weak self] result in self?.monitor.usage.observeTest(result) }
        events.start()
        panel.delegate = self
        monitor.flight.didStart = { [weak self] in self?.monitor.refresh(inventory: false) }
        monitor.updateStatus = { [weak self] in self?.updateStatus() }
        desktopPet.start()
        if menuBar {
            enterMenuBar()
            monitor.refresh()
        } else {
            showWindow()
        }
    }

    @objc private func systemLanguageChanged() { Presentation.shared.resolveLanguage() }
    func applicationDidBecomeActive(_ notification: Notification) {
        monitor.appActive = true
        systemLanguageChanged()
    }
    func applicationDidResignActive(_ notification: Notification) { monitor.appActive = false }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        switch termination {
        case .ready: return .terminateNow
        case .cleaning: return .terminateCancel
        case .idle: break
        }
        monitor.usage.shutdown()
        monitor.interfaceSharing.shutdown()
        if setupWindow != nil { return .terminateNow }
        desktopPet.stop()
        events.stop()
        guard monitor.flight.active != nil || monitor.flight.busy || DriveTestModel.shared.running || ExplorerModel.activeExperiment != nil else {
            return .terminateNow
        }
        // The modal quit loop can block main-actor work. Complete the app's own tasks
        // on the regular run loop before making the final termination request.
        termination = .cleaning
        Task {
            await ExplorerModel.activeExperiment?.stopExperimentForTermination()
            await DriveTestModel.shared.stopForTermination()
            await monitor.flight.shutdown()
            termination = .ready
            sender.terminate(nil)
        }
        return .terminateCancel
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if let setupWindow {
            setupWindow.makeKeyAndOrderFront(nil)
        } else if let button = statusItem?.button {
            if !panel.isShown { togglePanel(button) }
        } else if window?.isVisible != true {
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
            window.delegate = self
            window.title = "MakkuroScope"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            window.isReleasedWhenClosed = false
            window.setContentSize(NSSize(width: 1070, height: 762))
            window.center()
            window.setFrameAutosaveName("Overview")
            self.window = window
        }
        monitor.inspectorVisible = true
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
        monitor.refresh()
    }

    private func enterMenuBar() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "waveform.path.ecg", accessibilityDescription: "MakkuroScope")
        item.button?.toolTip = "MakkuroScope"
        item.button?.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        item.button?.target = self
        item.button?.action = #selector(togglePanel(_:))
        statusItem = item
        updateStatus()
        monitor.inspectorVisible = false
        panel.behavior = .transient
        panel.animates = true
        window?.orderOut(nil)
        window = nil
        NSApp.setActivationPolicy(.accessory)
        UserDefaults.standard.set(true, forKey: preference)
    }

    func windowWillClose(_ notification: Notification) {
        if let setupWindow, notification.object as? NSWindow === setupWindow {
            NSApp.terminate(nil)
            return
        }
        monitor.inspectorVisible = false
        window = nil
    }

    func windowDidMiniaturize(_ notification: Notification) { monitor.inspectorVisible = false }
    func windowDidDeminiaturize(_ notification: Notification) {
        monitor.inspectorVisible = true
        monitor.refresh()
    }

    func popoverDidClose(_ notification: Notification) {
        if statusItem != nil && !panel.isShown {
            monitor.inspectorVisible = false
            panel.contentViewController = nil
        }
    }

    private func updateStatus() {
        guard let item = statusItem, let button = item.button else { return }
        let labels = monitor.statusPins.compactMap { key in
            monitor.metrics.first { $0.id == key }?.compactText
        }
        let text = labels.joined(separator: "  ")
        guard button.title != text else { return }
        if button.title.isEmpty != text.isEmpty {
            item.length = text.isEmpty ? NSStatusItem.squareLength : NSStatusItem.variableLength
            button.imagePosition = text.isEmpty ? .imageOnly : .imageLeading
        }
        button.title = text
        button.toolTip = text.isEmpty ? "MakkuroScope" : "MakkuroScope · " + text
    }

    @objc private func togglePanel(_ sender: NSStatusBarButton) {
        if panel.isShown {
            panel.performClose(nil)
        } else {
            panel.contentViewController = NSHostingController(
                rootView: Dashboard(monitor: monitor, compact: true) { [weak self] in
                    self?.showWindow()
                }
            )
            monitor.inspectorVisible = true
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
        appMenu.addItem(withTitle: tr("About MakkuroScope"),
                        action: #selector(about), keyEquivalent: "").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: tr("Preferences…"), action: #selector(settings), keyEquivalent: ",").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: tr("Quit MakkuroScope"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        let file = NSMenu(title: tr("File"))
        let fileItem = main.addItem(withTitle: tr("File"), action: nil, keyEquivalent: "")
        main.setSubmenu(file, for: fileItem)
        file.addItem(withTitle: tr("Refresh"), action: #selector(refresh), keyEquivalent: "r").target = self
        file.addItem(withTitle: tr("Close"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        let edit = NSMenu(title: tr("Edit"))
        let editItem = main.addItem(withTitle: tr("Edit"), action: nil, keyEquivalent: "")
        main.setSubmenu(edit, for: editItem)
        for (title, action, key) in [(tr("Cut"), "cut:", "x"), (tr("Copy"), "copy:", "c"),
                                     (tr("Paste"), "paste:", "v"), (tr("Select All"), "selectAll:", "a")] {
            edit.addItem(withTitle: title, action: NSSelectorFromString(action), keyEquivalent: key)
        }
        NSApp.mainMenu = main
    }

    @objc private func settings() {
        if let setupWindow { setupWindow.makeKeyAndOrderFront(nil); return }
        Presentation.shared.aboutLineID = nil
        monitor.page = .settings
        revealDashboard()
    }

    @objc private func about() {
        if let setupWindow { setupWindow.makeKeyAndOrderFront(nil); return }
        revealDashboard()
        Presentation.shared.showAbout()
    }

    private func revealDashboard() {
        if let button = statusItem?.button {
            if !panel.isShown { togglePanel(button) }
        } else if window?.isVisible != true { showWindow() }
        else { window?.makeKeyAndOrderFront(nil) }
    }

    @objc private func refresh() {
        if setupWindow == nil { monitor.refresh() }
    }
}
