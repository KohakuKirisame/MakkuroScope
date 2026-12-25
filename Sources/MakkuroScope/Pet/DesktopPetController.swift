// SPDX-License-Identifier: AGPL-3.0-only

import AppKit
import Kotodama
import SwiftUI

@MainActor
final class DesktopPetController: NSObject {
    private let monitor: Monitor
    private let openSettings: () -> Void
    private let preferences = PetPreferences.shared
    private let interaction = PetInteraction()
    private var panel: NSPanel?
    private var bubble: NSPanel?
    private var schedule: Task<Void, Never>?
    private var reaction: Task<Void, Never>?
    private let positionKey = "pet.position"

    init(monitor: Monitor, openSettings: @escaping () -> Void) {
        self.monitor = monitor
        self.openSettings = openSettings
    }

    func start() {
        preferences.onChange = { [weak self] in self?.update() }
        NotificationCenter.default.addObserver(self, selector: #selector(position),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        if preferences.enabled { preferences.loadIfNeeded() }
        update()
    }

    func stop() {
        NotificationCenter.default.removeObserver(self)
        preferences.onChange = nil
        close()
    }

    private func close() {
        schedule?.cancel()
        schedule = nil
        dismissBubble()
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
        interaction.drag = nil
        interaction.gaze = nil
    }

    private func window() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.isExcludedFromWindowsMenu = true
        return panel
    }

    private func update() {
        guard preferences.enabled, preferences.sprite != nil else { close(); return }
        interaction.gaze = nil
        if panel == nil {
            let window = window()
            let host = PetHost(rootView: PetView(monitor: monitor, interaction: interaction))
            host.controller = self
            host.sizingOptions = []
            window.acceptsMouseMovedEvents = true
            window.contentView = host
            panel = window
        }
        position()
        panel?.orderFrontRegardless()
        if preferences.bubbles, schedule == nil {
            schedule = Task { [weak self] in
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .seconds(Int.random(in: 480...1200))) }
                    catch { return }
                    guard let self else { return }
                    if self.interaction.drag == nil && self.bubble == nil { self.speak(.wave) }
                }
            }
        } else if !preferences.bubbles {
            schedule?.cancel()
            schedule = nil
            dismissBubble()
        }
    }

    @objc private func position() {
        guard let panel, let main = NSScreen.main?.visibleFrame else { return }
        dismissBubble()
        let size = PetView.size(for: preferences.pins)
        var frame = NSRect(x: main.maxX - size.width - 30, y: main.minY + 28, width: size.width, height: size.height)
        if let saved = UserDefaults.standard.array(forKey: positionKey) as? [Double], saved.count == 2,
           saved.allSatisfy(\.isFinite) {
            frame.origin = NSPoint(x: saved[0] - size.width / 2, y: saved[1])
        }
        let bounds = NSScreen.screens.first { $0.frame.contains(NSPoint(x: frame.midX, y: frame.midY)) }?.visibleFrame ?? main
        panel.setFrame(clamp(frame, to: bounds), display: true)
    }

    private func clamp(_ frame: NSRect, to bounds: NSRect) -> NSRect {
        var result = frame
        result.origin.x = max(bounds.minX, min(frame.minX, bounds.maxX - frame.width))
        result.origin.y = max(bounds.minY, min(frame.minY, bounds.maxY - frame.height))
        return result
    }

    fileprivate func move(to origin: NSPoint) {
        guard let panel else { return }
        dismissBubble()
        interaction.drag = origin.x < panel.frame.minX ? .left : .right
        panel.setFrameOrigin(origin)
    }

    fileprivate func dropped() {
        interaction.drag = nil
        interaction.gaze = nil
        guard let panel, let bounds = (panel.screen ?? NSScreen.main)?.visibleFrame else { return }
        let frame = clamp(panel.frame, to: bounds)
        panel.setFrame(frame, display: true)
        UserDefaults.standard.set([Double(frame.midX), Double(frame.minY)], forKey: positionKey)
    }

    fileprivate func look(at point: NSPoint?) {
        guard let point, let panel, preferences.sprite?.hasDirections == true else {
            interaction.gaze = nil
            return
        }
        interaction.gaze = PetMotion.gaze(dx: point.x - panel.frame.midX, dy: point.y - panel.frame.maxY + 59)
    }

    fileprivate func contextMenu(_ event: NSEvent, view: NSView) {
        let menu = NSMenu()
        menu.addItem(withTitle: tr("Another line"), action: #selector(clicked), keyEquivalent: "").target = self
        menu.addItem(withTitle: tr("Preferences…"), action: #selector(settings), keyEquivalent: "").target = self
        menu.addItem(withTitle: tr("Open Pet Folder"), action: #selector(openLibrary), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: tr("Hide desktop pet"), action: #selector(hide), keyEquivalent: "").target = self
        NSMenu.popUpContextMenu(menu, with: event, for: view)
    }

    @objc private func settings() { openSettings() }
    @objc private func openLibrary() { preferences.openLibrary() }
    @objc private func hide() { preferences.enabled = false }
    @objc fileprivate func clicked() { speak(.jump) }

    private func speak(_ motion: PetMotion) {
        let settings = Presentation.shared
        let lines = settings.labels.catalog.lines
        guard let panel, let screen = panel.screen,
              let id = settings.lineDeck.draw(from: lines), let line = lines[id] else { return }
        dismissBubble()
        let bubble = window()
        let host = NSHostingView(rootView: PetBubble(text: line))
        let size = host.fittingSize
        let bounds = screen.visibleFrame
        let y = panel.frame.maxY + size.height <= bounds.maxY ? panel.frame.maxY : panel.frame.minY - size.height
        let frame = NSRect(x: panel.frame.midX - size.width / 2, y: y, width: size.width, height: size.height)
        bubble.ignoresMouseEvents = true
        bubble.contentView = host
        bubble.setFrame(clamp(frame, to: bounds), display: true)
        bubble.orderFrontRegardless()
        self.bubble = bubble
        interaction.reaction = motion
        reaction = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(motion.milliseconds.reduce(0, +)))
                self?.interaction.reaction = nil
                try await Task.sleep(for: .seconds(10))
                self?.dismissBubble()
            } catch {}
        }
    }

    private func dismissBubble() {
        reaction?.cancel()
        reaction = nil
        interaction.reaction = nil
        bubble?.orderOut(nil)
        bubble = nil
    }
}

private final class PetHost: NSHostingView<PetView> {
    weak var controller: DesktopPetController?
    private var start: NSPoint?
    private var original = NSPoint.zero
    private var dragged = false

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.inVisibleRect, .activeAlways, .mouseMoved, .mouseEnteredAndExited],
                                           owner: self))
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? { self }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseMoved(with event: NSEvent) { controller?.look(at: NSEvent.mouseLocation) }
    override func mouseExited(with event: NSEvent) { controller?.look(at: nil) }
    override func rightMouseDown(with event: NSEvent) { controller?.contextMenu(event, view: self) }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) { rightMouseDown(with: event); return }
        start = NSEvent.mouseLocation
        original = window?.frame.origin ?? .zero
        dragged = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start else { return }
        let point = NSEvent.mouseLocation
        let dx = point.x - start.x, dy = point.y - start.y
        guard dragged || hypot(dx, dy) >= 3 else { return }
        dragged = true
        controller?.move(to: NSPoint(x: original.x + dx, y: original.y + dy))
    }

    override func mouseUp(with event: NSEvent) {
        guard start != nil else { return }
        start = nil
        if dragged { controller?.dropped() } else { controller?.clicked() }
    }
}
