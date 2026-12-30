import Foundation

struct CPUSample {
    var overall: Double            // 0..100
    var thermal: ProcessInfo.ThermalState
}

/// The kernel's own verdict on memory, which is what actually predicts trouble:
/// a Mac is routinely near 90% used with nothing wrong.
enum MemoryPressure {
    case normal, warning, critical

    /// `kern.memorystatus_vm_pressure_level`: 1 normal, 2 warning, 4 critical.
    init(level: Int) {
        switch level {
        case 2: self = .warning
        case 4: self = .critical
        default: self = .normal
        }
    }

    /// Where this state sits on the 0..100 load colour scale.
    var load: Double {
        switch self {
        case .normal: return 0
        case .warning: return 60
        case .critical: return 100
        }
    }
}

struct MemorySample {
    var totalGB: Double
    var usedGB: Double
    var percent: Double            // 0..100
    var swapUsedGB: Double
    var pressure: MemoryPressure
}

struct GPUSample {
    var utilization: Double?       // 0..100, nil if unavailable
}

struct NetworkSample {
    var downloadBps: Double?
    var uploadBps: Double?
    var downloadHistory: [Double]
    var uploadHistory: [Double]
}

struct DiskSample {
    var totalGB: Double
    var freeGB: Double
    var percent: Double            // capacity used, 0..100
    var readBps: Double
    var writeBps: Double

    /// Under 10% free is when a Mac starts to struggle and renders start to fail.
    var isLow: Bool { totalGB > 0 && freeGB < totalGB * 0.1 }
}

struct WeeklyUsage: Sendable {
    static let week: TimeInterval = 7 * 86_400
    static let staleAfter: TimeInterval = 15 * 60
    // Outlast the closed panel's 30-minute retry without carrying a reading indefinitely.
    static let maxAgeWithoutReset: TimeInterval = 60 * 60

    var percent: Double            // weekly allowance used, 0..100
    var resets: String?            // as Claude Code words it, no year or zone
    var resetAt: Date?
    var readAt: Date

    /// Worded like `/usage`, so the row doesn't change depending on the source.
    static func resetText(_ date: Date, zone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = zone
        formatter.amSymbol = "am"
        formatter.pmSymbol = "pm"
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        formatter.dateFormat = calendar.component(.minute, from: date) == 0 ? "MMM d 'at' ha" : "MMM d 'at' h:mma"
        return formatter.string(from: date)
    }

    func weekElapsed(at now: Date) -> Double? {
        guard let resetAt else { return nil }
        return min(1, max(0, 1 - resetAt.timeIntervalSince(now) / Self.week))
    }

    func isExpired(at now: Date) -> Bool {
        now < readAt || now >= (resetAt ?? readAt.addingTimeInterval(Self.maxAgeWithoutReset))
    }
}

struct ProcessEntry: Sendable, Identifiable {
    let id: String
    var name: String               // resolved app name, not the executable
    var cpuTenths: Int             // 1000 is the whole Mac
    var memoryGB: Double
    var bundlePath: String?        // .app bundle, when the row is a real app
    var executablePath: String     // for the tooltip: what actually ran
    var instances: Int             // processes merged into this row

    var cpuText: String { String(format: "%.1f%%", Double(cpuTenths) / 10) }
}

struct TopProcesses: Sendable {
    static let visibleCount = 3

    var cpu: [ProcessEntry] = []
    var memory: [ProcessEntry] = []
    var busyTenths: Int?

    // Subtract the numbers people see, so rounding never loses a tenth.
    var cpuBreakdown: String? {
        guard let busyTenths else { return nil }
        let other = busyTenths - cpu.reduce(0) { $0 + $1.cpuTenths }
        var lines = ["CPU across all cores"] + cpu.map { "\($0.name)  \($0.cpuText)" }
        lines.append(String(format: "Other processes  %.1f%%", Double(other) / 10))
        lines.append(String(format: "Idle  %.1f%%", Double(1000 - busyTenths) / 10))
        return lines.joined(separator: "\n")
    }
}

/// Time-aligned histories for the three load graphs.
///
/// The series start empty and grow to `capacity` rather than being pre-filled
/// with zeros: a zero is a real reading, and padding with them drew a fake flat
/// line across the graph for the first minutes after launch. Views scale x
/// against `capacity` and right-anchor, so a partial series fills in from the
/// right the way every other system graph does.
struct MetricHistory {
    static let capacity = 60

    var cpu: [Double] = []
    var gpu: [Double] = []
    var memory: [Double] = []

    /// Count samples from the right, where every series has its newest point.
    func offset(at x: CGFloat, width: CGFloat) -> Int? {
        guard width > 0, width.isFinite, (0...width).contains(x) else { return nil }
        // Each bar owns one complete slot, including half a gap on each side.
        let slot = Int(x / (width / CGFloat(Self.capacity)))
        let index = max(0, Self.capacity - 1 - slot)
        return cpu.indices.contains(index) ? index : nil
    }
}

extension Array where Element == Double {
    func reading(ticksAgo offset: Int) -> Double? {
        guard indices.contains(offset) else { return nil }
        return self[count - 1 - offset]
    }

    mutating func pushToHistory(_ value: Double) {
        append(value)
        if count > MetricHistory.capacity { removeFirst(count - MetricHistory.capacity) }
    }
}

struct Snapshot {
    var cpu: CPUSample
    var memory: MemorySample?
    var gpu: GPUSample
    var disk: DiskSample
    var network: NetworkSample
    var history: MetricHistory
}
