// SPDX-License-Identifier: AGPL-3.0-only

import AppKit
import IOKit

private let inventoryChanged = Notification.Name("MakkuroScope.inventoryChanged")

private func drain(_ iterator: io_iterator_t) {
    while true {
        let handle = IOIteratorNext(iterator)
        if handle == IO_OBJECT_NULL { break }
        IOObjectRelease(handle)
    }
}

/// IOKit delivers both matching and termination callbacks on the main queue.
@MainActor
final class HardwareEvents {
    private var service: IONotificationPortRef?
    private var iterators: [io_iterator_t] = []
    private var debounce: Task<Void, Never>?
    private let monitor: Monitor
    private var sampling: Task<Void, Never>?

    init(monitor: Monitor) { self.monitor = monitor }

    func start() {
        let center = NotificationCenter.default
        for name in [inventoryChanged, NSApplication.didChangeScreenParametersNotification] {
            center.addObserver(self, selector: #selector(schedule), name: name, object: nil)
        }
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(sleep), name: NSWorkspace.willSleepNotification, object: nil)
        workspace.addObserver(self, selector: #selector(wake), name: NSWorkspace.didWakeNotification, object: nil)
        if let source = IONotificationPortCreate(kIOMainPortDefault) {
            service = source
            IONotificationPortSetDispatchQueue(source, .main)
            for name in ["IOUSBHostDevice", "IOBlockStorageDriver", "AppleUSBHostController", "IOThunderboltSwitch",
                         "IOPortTransportStateDisplayPort", "IOPortTransportComponentCCUSBPDSOPp",
                         "AppleHDMIPortController", "AppleSDXCSlot", "IOMedia", "IOEthernetInterface"] {
                for event in [kIOFirstMatchNotification, kIOTerminatedNotification] {
                    guard let match = IOServiceMatching(name) else { continue }
                    var iterator: io_iterator_t = IO_OBJECT_NULL
                    let status = IOServiceAddMatchingNotification(source, event, match, { _, iterator in
                        drain(iterator)
                        NotificationCenter.default.post(name: inventoryChanged, object: nil)
                    }, nil, &iterator)
                    if status == KERN_SUCCESS && iterator != IO_OBJECT_NULL {
                        iterators.append(iterator)
                        drain(iterator)
                    }
                }
            }
        }
        monitor.intervalChanged = { [weak self] in
            guard let self, self.sampling != nil else { return }
            self.beginSampling()
        }
        beginSampling()
    }

    private func beginSampling() {
        sampling?.cancel()
        let period = Duration.seconds(monitor.sampleInterval)
        let tolerance = min(period / 20, .milliseconds(200))
        sampling = Task { [weak monitor] in
            let clock = ContinuousClock()
            var deadline = clock.now + period
            while !Task.isCancelled {
                do { try await clock.sleep(until: deadline, tolerance: tolerance) }
                catch { return }
                guard !Task.isCancelled, let monitor else { return }
                monitor.refresh(inventory: false)
                deadline += period
                // Skip a missed tick instead of collecting a burst after a stall.
                if deadline <= clock.now { deadline = clock.now + period }
            }
        }
    }

    @objc private func schedule() {
        debounce?.cancel()
        debounce = Task { [weak monitor] in
            do { try await Task.sleep(for: .milliseconds(220)) }
            catch { return }
            monitor?.refresh()
        }
    }

    @objc private func sleep() {
        sampling?.cancel()
        sampling = nil
        debounce?.cancel()
        monitor.pause()
    }

    @objc private func wake() {
        monitor.resume()
        beginSampling()
    }

    func stop() {
        sampling?.cancel()
        sampling = nil
        monitor.intervalChanged = nil
        debounce?.cancel()
        monitor.pause(forSleep: false)
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        for iterator in iterators { IOObjectRelease(iterator) }
        iterators.removeAll()
        if let service { IONotificationPortDestroy(service) }
        service = nil
    }
}
