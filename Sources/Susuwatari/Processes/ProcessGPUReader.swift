// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import IOKit

enum ProcessGPUReader {
    static func collect() -> [ProcessGPUClient]? {
        guard let match = IOServiceMatching("IOAccelerator") else { return nil }
        var accelerators: io_iterator_t = IO_OBJECT_NULL
        guard IOServiceGetMatchingServices(kIOMainPortDefault, match, &accelerators) == KERN_SUCCESS,
              accelerators != IO_OBJECT_NULL else { return nil }
        defer { IOObjectRelease(accelerators) }
        var result: [ProcessGPUClient] = []
        while true {
            let accelerator = IOIteratorNext(accelerators)
            guard accelerator != IO_OBJECT_NULL else { break }
            defer { IOObjectRelease(accelerator) }
            guard let clients = clients(accelerator) else { return nil }
            result.append(contentsOf: clients)
        }
        return IOIteratorIsValid(accelerators) != 0 ? result : nil
    }

    private static func clients(_ accelerator: io_registry_entry_t) -> [ProcessGPUClient]? {
        var iterator: io_iterator_t = IO_OBJECT_NULL
        guard IORegistryEntryGetChildIterator(accelerator, kIOServicePlane, &iterator) == KERN_SUCCESS,
              iterator != IO_OBJECT_NULL else { return nil }
        defer { IOObjectRelease(iterator) }
        var result: [ProcessGPUClient] = []
        while true {
            let client = IOIteratorNext(iterator)
            guard client != IO_OBJECT_NULL else { break }
            defer { IOObjectRelease(client) }
            guard let creator = IORegistryEntryCreateCFProperty(client, "IOUserClientCreator" as CFString,
                                                               kCFAllocatorDefault, 0)?.takeRetainedValue() as? String,
                  let pid = creatorPID(creator) else { continue }
            var registryID: UInt64 = 0
            guard IORegistryEntryGetRegistryEntryID(client, &registryID) == KERN_SUCCESS else { return nil }
            let value = IORegistryEntryCreateCFProperty(client, "AppUsage" as CFString,
                                                       kCFAllocatorDefault, 0)?.takeRetainedValue()
            let queues = value as? [[String: Any]]
            result.append(ProcessGPUClient(registryID: registryID, pid: pid,
                                           queueCount: queues?.count ?? 0, nanoseconds: accumulatedTime(queues)))
        }
        return IOIteratorIsValid(iterator) != 0 ? result : nil
    }

    static func creatorPID(_ value: String) -> Int32? {
        guard value.hasPrefix("pid ") else { return nil }
        let digits = value.dropFirst(4).prefix(while: { $0 != "," })
        guard !digits.isEmpty, digits.allSatisfy({ $0.isASCII && $0.isNumber }),
              let pid = Int32(digits), pid >= 0 else { return nil }
        return pid
    }

    static func accumulatedTime(_ queues: [[String: Any]]?) -> UInt64? {
        guard let queues, !queues.isEmpty else { return nil }
        var total: UInt64 = 0
        for queue in queues {
            guard let number = queue["accumulatedGPUTime"] as? NSNumber,
                  CFGetTypeID(number) == CFNumberGetTypeID(),
                  let value = UInt64(exactly: number) else { return nil }
            let (sum, overflow) = total.addingReportingOverflow(value)
            guard !overflow else { return nil }
            total = sum
        }
        return total
    }
}
