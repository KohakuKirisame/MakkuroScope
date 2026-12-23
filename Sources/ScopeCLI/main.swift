// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import ScopeCore
import Susuwatari
import Dango
import Calcifer

private let usage = """
Usage: makkuro [--json | --topology [text|json|svg]]
  Print a hardware report for this Mac or export the USB device tree.
  --json      Output the full snapshot with ISO 8601 timestamps.
  --topology  Output the USB tree as text (default), JSON, or SVG.
  -h, --help  Print this help.
"""

func printSections(_ sections: [HardwareSection]) {
    for section in sections {
        print("  \(section.title)")
        for field in section.rows {
            print("    \(field.label): \(field.value ?? "Unavailable")")
        }
    }
}

func printReport(_ snapshot: Snapshot) {
    print("MakkuroScope  \(snapshot.capturedAt.ISO8601Format())")
    print("macOS \(snapshot.macOS) · \(snapshot.logicalCPUCount) logical CPUs · \(snapshot.memoryLabel) memory")
    print("Thermal state: \(snapshot.thermalState ?? "Unavailable")")
    let power = snapshot.power
    print("Power source: \(power?.source?.rawValue ?? "Unavailable")")
    print("Battery: \(power?.batteryPercent.map { "\($0)%" } ?? "Unavailable")")
    print("Charging: \(power?.isCharging.map { $0 ? "Yes" : "No" } ?? "Unavailable")")
    print("Adapter rating: \(power?.adapterWatts.map { "\($0) W" } ?? "Unavailable")")
    if let ports = snapshot.ports {
        for port in ports {
            print("\n\(port.id) · \(port.statusLabel) · \(port.transportLabel)")
            printSections(port.detailSections)
        }
    } else { print("Built-in port data unavailable") }
    print("\nPower")
    if let power {
        printSections(power.detailSections)
    } else { print("  Unavailable") }
    print("\nDisplays")
    printSections(snapshot.displays.sections)
    if snapshot.displays.screens == nil { print("  Display modes unavailable") }
    for device in snapshot.usbDevices ?? [] {
        print("USB · VID \(device.vendorHex ?? "—") · PID \(device.productHex ?? "—") · Class \(device.classHex ?? "—")")
    }
    print("\n" + (snapshot.topology?.textReport ?? "USB topology unavailable"))
}

let arguments = Array(CommandLine.arguments.dropFirst())
do {
    switch arguments {
    case []: printReport(Snapshot.capture())
    case ["--json"]: print(try Snapshot.capture().json())
    case ["--topology"], ["--topology", "text"], ["--topology", "json"], ["--topology", "svg"]:
        guard let tree = USBTopology.capture() else {
            FileHandle.standardError.write(Data("USB topology unavailable\n".utf8))
            exit(EXIT_FAILURE)
        }
        switch arguments.last {
        case "json": print(String(decoding: try tree.jsonData(), as: UTF8.self))
        case "svg": print(tree.svgDocument)
        default: print(tree.textReport)
        }
    case ["-h"], ["--help"]: print(usage)
    default:
        FileHandle.standardError.write(Data("\(usage)\n".utf8))
        exit(64)
    }
} catch {
    FileHandle.standardError.write(Data("Cannot export hardware data: \(error)\n".utf8))
    exit(EXIT_FAILURE)
}
