// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Accelerate
import Metal
import Susuwatari

enum LoadWorkload: Sendable {
    case cpu
    case gpu(MetalLoad)
    case memory
    case storage(DriveVolume, confirmed: Bool)

    init(kind: LoadKind, volume: DriveVolume?, confirmed: Bool) throws {
        switch kind {
        case .cpu: self = .cpu
        case .gpu: self = .gpu(try MetalLoad())
        case .memory: self = .memory
        case .externalStorage:
            guard let volume else { throw InterfaceError.invalid("Select an external volume") }
            self = .storage(volume, confirmed: confirmed)
        }
    }

    func run(until deadline: ContinuousClock.Instant) throws {
        try LoadExperiment.checkSafety()
        guard ContinuousClock.now < deadline else {
            throw InterfaceError.invalid("The load interval expired before sampling finished.")
        }
        switch self {
        case .cpu:
            var value = 0.1
            while ContinuousClock.now < deadline {
                try LoadExperiment.checkSafety()
                for index in 1...32_768 { value = sin(value + Double(index) * 0.001) + 1.01 }
                guard value.isFinite else { throw InterfaceError.invalid("The CPU calculation failed.") }
            }
        case .gpu(let load):
            try load.run(until: deadline)
        case .memory:
            // Stream across two alternating 32 MiB regions. Accelerate performs
            // the reads and writes even in an optimized release build.
            let size = 32 * 1_024 * 1_024
            guard let allocation = malloc(size * 2) else {
                throw InterfaceError.invalid("Could not allocate the memory test buffers.")
            }
            defer { free(allocation) }
            let count = size / MemoryLayout<Float>.stride
            var source = allocation.bindMemory(to: Float.self, capacity: count * 2)
            var destination = source.advanced(by: count)
            var scale: Float = 0.999, offset: Float = 0.001
            vDSP_vfill(&offset, source, 1, vDSP_Length(count))
            while ContinuousClock.now < deadline {
                try LoadExperiment.checkSafety()
                vDSP_vsmsa(source, 1, &scale, &offset, destination, 1, vDSP_Length(count))
                swap(&source, &destination)
            }
        case .storage(let volume, let confirmed):
            try DriveTest.runReadLoad(volume: volume, confirmed: confirmed, until: deadline, check: LoadExperiment.checkSafety)
        }
    }
}

/// Compile before the baseline so shader compilation is outside the load window.
/// Submit only one bounded compute command at a time.
struct MetalLoad: Sendable {
    private let queue: any MTLCommandQueue
    private let pipeline: any MTLComputePipelineState

    init() throws {
        let unavailable = InterfaceError.invalid("Metal compute is unavailable on this Mac.")
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { throw unavailable }
        let source = """
        #include <metal_stdlib>
        using namespace metal;
        kernel void sibylLoad(device float *out [[buffer(0)]], uint i [[thread_position_in_grid]]) {
            float x = float(i) * 0.001f;
            for (int j = 0; j < 256; ++j) { x = sin(x + float(j) * 0.01f); }
            out[i] = x;
        }
        """
        guard let library = try? device.makeLibrary(source: source, options: nil),
              let function = library.makeFunction(name: "sibylLoad"),
              let pipeline = try? device.makeComputePipelineState(function: function) else { throw unavailable }
        self.queue = queue
        self.pipeline = pipeline
    }

    func run(until deadline: ContinuousClock.Instant) throws {
        guard let output = queue.device.makeBuffer(length: 1_024 * 1_024, options: .storageModePrivate) else {
            throw InterfaceError.invalid("The Metal compute command failed.")
        }
        while ContinuousClock.now < deadline {
            try LoadExperiment.checkSafety()
            try autoreleasepool { try dispatch(output) }
        }
    }

    private func dispatch(_ output: any MTLBuffer) throws {
        let failed = InterfaceError.invalid("The Metal compute command failed.")
        guard let command = queue.makeCommandBuffer(),
              let encoder = command.makeComputeCommandEncoder() else { throw failed }
        encoder.setComputePipelineState(pipeline)
        encoder.setBuffer(output, offset: 0, index: 0)
        let width = pipeline.threadExecutionWidth
        let groups = output.length / MemoryLayout<Float>.stride / width
        encoder.dispatchThreadgroups(.init(width: groups, height: 1, depth: 1),
                                     threadsPerThreadgroup: .init(width: width, height: 1, depth: 1))
        encoder.endEncoding()
        command.commit()
        command.waitUntilCompleted()
        guard command.status == .completed else { throw failed }
    }
}
