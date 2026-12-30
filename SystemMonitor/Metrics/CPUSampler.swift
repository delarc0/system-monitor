import Darwin
import Foundation

/// Overall CPU load from the delta of Mach tick counters across two reads.
///
/// Overall only, on purpose. Core types differ per chip (the M5 Max has Super and
/// Performance cores and no efficiency cores), so a per-type split needs the real
/// core map, and an order-based guess shipped wrong labels.
final class CPUSampler {
    private var previous: host_cpu_load_info?

    /// Nil on the first read, which has no baseline, and on a failed read.
    func sample() -> CPUSample? {
        guard let ticks = Self.readTicks() else { return nil }
        defer { previous = ticks }
        guard let previous, let overall = Self.usage(from: previous, to: ticks) else { return nil }
        return CPUSample(overall: overall, thermal: ProcessInfo.processInfo.thermalState)
    }

    // host_statistics can return the same cached totals throughout the
    // 200 ms opening sample. Read and sum the live processor counters.
    static func readTicks() -> host_cpu_load_info? {
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        var processors: natural_t = 0
        var buffer: processor_info_array_t?
        var count: mach_msg_type_number_t = 0
        let result = host_processor_info(host, PROCESSOR_CPU_LOAD_INFO, &processors, &buffer, &count)
        guard result == KERN_SUCCESS, let buffer else { return nil }
        defer {
            let bytes = vm_size_t(count) * vm_size_t(MemoryLayout<integer_t>.stride)
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: buffer), bytes)
        }
        guard processors > 0, count == 4 * processors else { return nil }
        var total = host_cpu_load_info()
        for i in stride(from: 0, to: Int(count), by: 4) {
            total.cpu_ticks.0 &+= UInt32(bitPattern: buffer[i])
            total.cpu_ticks.1 &+= UInt32(bitPattern: buffer[i + 1])
            total.cpu_ticks.2 &+= UInt32(bitPattern: buffer[i + 2])
            total.cpu_ticks.3 &+= UInt32(bitPattern: buffer[i + 3])
        }
        return total
    }

    static func usage(from last: host_cpu_load_info, to info: host_cpu_load_info) -> Double? {
        let user = Double(info.cpu_ticks.0 &- last.cpu_ticks.0)
        let system = Double(info.cpu_ticks.1 &- last.cpu_ticks.1)
        let idle = Double(info.cpu_ticks.2 &- last.cpu_ticks.2)
        let nice = Double(info.cpu_ticks.3 &- last.cpu_ticks.3)
        let total = user + system + idle + nice
        guard total > 0 else { return nil }

        return (user + system + nice) / total * 100
    }
}
