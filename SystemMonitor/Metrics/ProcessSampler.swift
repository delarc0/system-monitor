import Darwin
import Foundation

/// macOS exposes resource counters for the current user's processes without
/// privileges. Group helpers by their outermost bundle before ranking apps.
actor ProcessSampler {
    /// Keep the previous sample's paths. A busy Mac can have over 600 distinct
    /// executables, so clearing at a fixed limit missed on every pass.
    private var resolvedCache: [String: ResolvedApp] = [:]

    private struct ResolvedApp {
        let key: String
        let name: String
        let bundlePath: String?
    }

    private struct Aggregate {
        var cpu: Double
        var footprintGB: Double
        let app: ResolvedApp
        let path: String
        var count: Int
    }

    private var previous: Sample?

    /// Each panel opening gets a new sampler. Prime it over a short interval
    /// so the first ranking never averages in the time the panel was closed.
    func sampleTops(count: Int) async -> TopProcesses? {
        if previous == nil {
            guard let first = Self.readCounters() else { return nil }
            previous = first
            try? await Task.sleep(for: .milliseconds(200))
        }
        guard !Task.isCancelled, let last = previous, let current = Self.readCounters() else { return nil }
        previous = current
        let elapsed = current.time - last.time
        guard elapsed > 0, elapsed <= RateCounter.maxGap else { return nil }

        let ticks = elapsed * Self.ticksPerSecond
        var buffer = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        var rows: [ProcessRow] = []
        rows.reserveCapacity(current.counters.count)
        for (pid, counter) in current.counters {
            guard !Task.isCancelled else { return nil }
            let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
            guard length > 0 else { continue } // Exited since enumeration.
            rows.append(ProcessRow(
                executablePath: String(decoding: buffer.prefix(Int(length)), as: UTF8.self),
                cpu: counter.cpu(since: last.counters[pid], baselineTicks: last.uptimeTicks, elapsedTicks: ticks),
                footprintGB: counter.footprintGB
            ))
        }
        // The dashboard has its own clock. Measure idle over the exact interval
        // used for these processes, including the short first sample on open.
        let overall = last.host.flatMap { start in
            current.host.flatMap { CPUSampler.usage(from: start, to: $0) }
        }
        return summarize(rows, count: count, logicalCPUs: ProcessInfo.processInfo.activeProcessorCount,
                         overall: overall)
    }

    func summarize(_ rows: [ProcessRow], count: Int, logicalCPUs: Int, overall: Double?) -> TopProcesses? {
        guard !rows.isEmpty else { return nil }
        var current: [String: ResolvedApp] = [:]
        var aggregate: [String: Aggregate] = [:]
        for row in rows {
            let path = row.executablePath
            let app = current[path] ?? resolvedCache[path] ?? resolve(path)
            current[path] = app
            // Copies can share a Finder name but have different reveal targets.
            let key = app.key
            aggregate[key, default: Aggregate(cpu: 0, footprintGB: 0, app: app, path: path, count: 0)].cpu += row.cpu
            aggregate[key]?.footprintGB += row.footprintGB
            aggregate[key]?.count += 1
        }
        resolvedCache = current

        func ranked(by metric: (Aggregate) -> Double) -> ArraySlice<(key: String, value: Aggregate)> {
            aggregate
                .filter { metric($0.value) > 0 }
                .sorted {
                    let a = metric($0.value), b = metric($1.value)
                    return a == b ? $0.key < $1.key : a > b
                }
                .prefix(max(0, count))
        }

        let cpu = ranked { $0.cpu }
        let cores = Double(max(1, logicalCPUs))
        let busy = overall.map { Int(($0 * 10).rounded()) }
        var remaining = busy ?? 1000
        // Kernel ticks and per-process time have different granularity. Only
        // scale down if the visible apps exceed the measured busy time.
        let sum = cpu.reduce(0.0) { $0 + $1.value.cpu }
        let scale = sum > 0 ? min(10 / cores, Double(remaining) / sum) : 10 / cores
        var shares: [String: Int] = [:]
        for (key, app) in cpu {
            let tenths = min(remaining, Int((app.cpu * scale).rounded()))
            shares[key] = tenths
            remaining -= tenths
        }

        func entry(_ key: String, _ value: Aggregate) -> ProcessEntry {
            ProcessEntry(
                id: key,
                name: value.app.name,
                cpuTenths: shares[key] ?? min(1000, Int((value.cpu * scale).rounded())),
                memoryGB: value.footprintGB,
                bundlePath: value.app.bundlePath,
                executablePath: value.path,
                instances: value.count
            )
        }
        return TopProcesses(cpu: cpu.map(entry), memory: ranked { $0.footprintGB }.map(entry), busyTenths: busy)
    }

    // MARK: - Name resolution

    /// A handful of system processes whose human name is Apple's own product
    /// name. Deliberately short: anything not listed keeps its real executable
    /// name rather than a label we made up.
    private static let systemNames: [String: String] = [
        "bird": "iCloud",
        "cloudd": "iCloud",
        "corespotlightd": "Spotlight",
        "mdsync": "Spotlight",
        "mdsyncd": "Spotlight",
        "mdworker": "Spotlight",
        "mdworker_shared": "Spotlight",
        "photoanalysisd": "Photos",
        "photolibraryd": "Photos",
        "WindowManager": "Window Manager"
    ]

    private func resolve(_ executablePath: String) -> ResolvedApp {
        if let bundlePath = outermostBundlePath(in: executablePath) {
            // The name Finder, the Dock and Spotlight show. Info.plist can't be used:
            // VS Code sets both name keys to "Code" while every surface says
            // "Visual Studio Code".
            let shown = Self.canReadMetadata(bundlePath)
                ? FileManager.default.displayName(atPath: bundlePath)
                : (bundlePath as NSString).lastPathComponent
            let name = shown.hasSuffix(".app") ? String(shown.dropLast(4)) : shown
            return ResolvedApp(key: bundlePath, name: name, bundlePath: bundlePath)
        }

        let executable = (executablePath as NSString).lastPathComponent
        let group = Self.systemNames[executable]
        return ResolvedApp(key: group ?? executablePath, name: group ?? executable, bundlePath: nil)
    }

    /// Looking up a name or icon inside Documents, Downloads or an external
    /// volume can prompt for file access just because someone ran an app there.
    static func canReadMetadata(_ path: String) -> Bool {
        path.hasPrefix("/Applications/") || path.hasPrefix("/System/") ||
            path.hasPrefix("/opt/homebrew/") || path.hasPrefix("/usr/local/") ||
            path.hasPrefix(NSHomeDirectory() + "/Applications/")
    }

    /// The *outermost* `.app` is what a person means by "the app": VS Code's
    /// renderer lives at `…/Visual Studio Code.app/Contents/Frameworks/Code
    /// Helper (Renderer).app/Contents/MacOS/…`, and the useful answer there is
    /// "Visual Studio Code", not the helper.
    private func outermostBundlePath(in executablePath: String) -> String? {
        let components = executablePath.split(separator: "/", omittingEmptySubsequences: false)
        guard let index = components.firstIndex(where: { $0.hasSuffix(".app") }) else { return nil }
        return components[...index].joined(separator: "/")
    }

    // MARK: - Native counters

    struct ProcessRow {
        let executablePath: String
        let cpu: Double  // Raw CPU time, 100% per logical processor.
        let footprintGB: Double
    }

    struct Counter {
        let started: UInt64
        let cpuTicks: UInt64
        let footprintGB: Double

        init(_ info: rusage_info_v2) {
            started = info.ri_proc_start_abstime
            cpuTicks = info.ri_user_time + info.ri_system_time
            // Resident size misses compressed and private GPU memory and counts shared mappings.
            footprintGB = Double(info.ri_phys_footprint) / 1_073_741_824
        }

        func cpu(since last: Counter?, baselineTicks: UInt64, elapsedTicks: Double) -> Double {
            guard elapsedTicks > 0 else { return 0 }
            if let last, started == last.started {
                guard cpuTicks >= last.cpuTicks else { return 0 }
                return 100 * Double(cpuTicks - last.cpuTicks) / elapsedTicks
            }
            // Only a process born inside the sample can contribute its entire lifetime.
            // A reused PID belongs to the new process.
            guard started >= baselineTicks else { return 0 }
            return 100 * Double(cpuTicks) / elapsedTicks
        }
    }

    private struct Sample {
        let time: TimeInterval
        let uptimeTicks: UInt64
        let host: host_cpu_load_info?
        let counters: [pid_t: Counter]
    }

    // libproc returns host ticks even when Rosetta presents a nanosecond clock.
    static let ticksPerSecond: Double = {
        var frequency: UInt64 = 0
        var size = MemoryLayout.size(ofValue: frequency)
        if sysctlbyname("hw.tbfrequency", &frequency, &size, nil, 0) == 0, frequency > 0 {
            return Double(frequency)
        }
        var scale = mach_timebase_info_data_t()
        mach_timebase_info(&scale)
        return 1e9 * Double(scale.denom) / Double(scale.numer)
    }()

    private static func readCounters() -> Sample? {
        let kind = UInt32(PROC_UID_ONLY)
        let uid = getuid()
        let bytes = proc_listpids(kind, uid, nil, 0)
        guard bytes > 0 else { return nil }
        let stride = MemoryLayout<pid_t>.stride
        var pids = [pid_t](repeating: 0, count: Int(bytes) / stride + 64)
        let filled = pids.withUnsafeMutableBytes {
            proc_listpids(kind, uid, $0.baseAddress, Int32($0.count))
        }
        guard filled > 0, Int(filled) < pids.count * stride else { return nil }

        let time = Double(clock_gettime_nsec_np(CLOCK_MONOTONIC)) / 1e9
        // The gap clock includes sleep. Process start times use host ticks excluding sleep.
        let uptimeTicks = UInt64(Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) * ticksPerSecond / 1e9)
        let host = CPUSampler.readTicks()
        var counters: [pid_t: Counter] = [:]
        counters.reserveCapacity(Int(filled) / stride)
        for pid in pids.prefix(Int(filled) / stride) where pid > 0 {
            guard !Task.isCancelled else { return nil }
            var info = rusage_info_v2()
            let status = withUnsafeMutablePointer(to: &info) { pointer in
                pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                    proc_pid_rusage(pid, RUSAGE_INFO_V2, $0)
                }
            }
            guard status == 0 else { continue }
            counters[pid] = Counter(info)
        }
        return counters.isEmpty ? nil : Sample(time: time, uptimeTicks: uptimeTicks, host: host, counters: counters)
    }
}
