// SPDX-License-Identifier: AGPL-3.0-only

import Darwin
import Foundation

enum SystemMemoryReader {
    static func read() -> (used: UInt64?, compressed: UInt64?) {
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        var pageSize: vm_size_t = 0
        guard host_page_size(host, &pageSize) == KERN_SUCCESS, pageSize > 0 else { return (nil, nil) }
        var statistics = vm_statistics64_data_t()
        let expected = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        var count = expected
        let status = withUnsafeMutablePointer(to: &statistics) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(expected)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        guard status == KERN_SUCCESS, count == expected else { return (nil, nil) }
        return memoryBytes(
            anonymousPages: UInt64(statistics.internal_page_count),
            purgeablePages: UInt64(statistics.purgeable_count),
            wiredPages: UInt64(statistics.wire_count),
            compressorPages: UInt64(statistics.compressor_page_count),
            pageSize: UInt64(pageSize)
        )
    }

    static func memoryBytes(anonymousPages: UInt64, purgeablePages: UInt64, wiredPages: UInt64,
                            compressorPages: UInt64, pageSize: UInt64) -> (used: UInt64?, compressed: UInt64?) {
        guard pageSize > 0 else { return (nil, nil) }
        let compressed = bytes(pages: compressorPages, pageSize: pageSize)
        guard anonymousPages >= purgeablePages else { return (nil, compressed) }
        let resident = (anonymousPages - purgeablePages).addingReportingOverflow(wiredPages)
        let used = resident.partialValue.addingReportingOverflow(compressorPages)
        guard !resident.overflow, !used.overflow else { return (nil, compressed) }
        return (bytes(pages: used.partialValue, pageSize: pageSize), compressed)
    }

    static func bytes(pages: UInt64, pageSize: UInt64) -> UInt64? {
        let result = pages.multipliedReportingOverflow(by: pageSize)
        return result.overflow ? nil : result.partialValue
    }

    static func pressureCategory(_ value: Int32) -> String? {
        switch value {
        case 1: "normal"
        case 2: "warning"
        case 4: "critical"
        default: nil
        }
    }

    static func pressure() -> String? {
        var value: Int32 = 0
        guard readSysctl("kern.memorystatus_vm_pressure_level", into: &value) else { return nil }
        return pressureCategory(value)
    }

    static func swap() -> (used: UInt64, total: UInt64)? {
        var value = xsw_usage()
        guard readSysctl("vm.swapusage", into: &value), value.xsu_used <= value.xsu_total else { return nil }
        return (value.xsu_used, value.xsu_total)
    }

    private static func readSysctl<T>(_ name: String, into value: inout T) -> Bool {
        var size = MemoryLayout<T>.size
        let status = withUnsafeMutablePointer(to: &value) { pointer in
            sysctlbyname(name, pointer, &size, nil, 0)
        }
        return status == 0 && size == MemoryLayout<T>.size
    }
}
