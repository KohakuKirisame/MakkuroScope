// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import ScopeCore

private let usage = """
Usage: makkuro [--json]
  Capture a hardware snapshot of this Mac.
  --json      Output JSON with ISO 8601 timestamps.
  -h, --help  Print this help.
"""

func printReport(_ snapshot: Snapshot) {
    print("MakkuroScope  \(snapshot.capturedAt.ISO8601Format())")
    print("macOS \(snapshot.macOS) · \(snapshot.logicalCPUCount) logical CPUs · \(snapshot.memoryLabel) memory")
    print("Thermal state: \(snapshot.thermalState ?? "Unavailable")")
    let power = snapshot.power
    print("Power source: \(power?.source?.rawValue ?? "Unavailable")")
    print("Battery: \(power?.batteryPercent.map { "\($0)%" } ?? "Unavailable")")
    print("Charging: \(power?.isCharging.map { $0 ? "Yes" : "No" } ?? "Unavailable")")
    print("Adapter rating: \(power?.adapterWatts.map { "\($0) W" } ?? "Unavailable")")

    print("\nBuilt-in ports · IOAccessoryManager")
    if let ports = snapshot.ports {
        for port in ports {
            print("  \(port.id)  \(port.statusLabel)  ·  \(port.transportLabel)")
            print("    Connections: \(port.connectionCount.map(String.init) ?? "Unavailable")  ·  Overcurrent events: \(port.overcurrentCount.map(String.init) ?? "Unavailable")")
        }
    } else {
        print("  Port information unavailable")
    }

    print("\nUSB devices · IOUSBHostDevice")
    if let devices = snapshot.usbDevices {
        if devices.isEmpty { print("  No devices reported") }
        for usb in devices {
            print("  VID \(usb.vendorHex ?? "—")  PID \(usb.productHex ?? "—")  Class \(usb.classHex ?? "—")")
        }
    } else {
        print("  USB enumeration unavailable")
    }
}

switch Array(CommandLine.arguments.dropFirst()) {
case []:
    printReport(Snapshot.capture())
case ["--json"]:
    do {
        print(try Snapshot.capture().json())
    } catch {
        FileHandle.standardError.write(Data("Cannot encode snapshot: \(error)\n".utf8))
        exit(EXIT_FAILURE)
    }
case ["-h"], ["--help"]:
    print(usage)
default:
    FileHandle.standardError.write(Data("\(usage)\n".utf8))
    exit(64)
}
