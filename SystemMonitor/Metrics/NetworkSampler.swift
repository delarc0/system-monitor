import Darwin
import Foundation

/// NET_RT_IFLIST2 can truncate byte counters to 32 bits even though its fields
/// are UInt64. The link MIB returns full totals in a single array of fixed records.
final class NetworkSampler {
    private var downloadRate = RateCounter()
    private var uploadRate = RateCounter()
    private var downloadHistory: [Double] = []
    private var uploadHistory: [Double] = []

    func sample() -> NetworkSample {
        let now = Date()
        let counters = readCounters()
        let down = downloadRate.rate(counters.in, now: now)
        let up = uploadRate.rate(counters.out, now: now)
        if let down, let up {
            downloadHistory.pushToHistory(down)
            uploadHistory.pushToHistory(up)
        } else {
            downloadHistory.removeAll(keepingCapacity: true)
            uploadHistory.removeAll(keepingCapacity: true)
        }
        return NetworkSample(
            downloadBps: down ?? 0,
            uploadBps: up ?? 0,
            downloadHistory: downloadHistory,
            uploadHistory: uploadHistory
        )
    }

    /// Interfaces that would double-count or add noise: `utun` (VPN/Tailscale, where
    /// the same bytes already traverse the physical link), `awdl`/`llw` (AirDrop
    /// and low-latency WLAN), `anpi` (internal baseband link), plus the usual
    /// virtual and bridged families.
    private static let skippedPrefixes = [
        "utun", "ipsec", "awdl", "llw", "anpi", "ap", "bridge", "gif", "stf", "feth", "vmenet"
    ]

    func readCounters() -> (in: [String: UInt64], out: [String: UInt64]) {
        var mib: [Int32] = [CTL_NET, PF_LINK, NETLINK_GENERIC, IFMIB_IFALLDATA, 0, IFDATA_GENERAL]
        let stride = MemoryLayout<ifmibdata>.stride
        var length = 0
        guard sysctl(&mib, u_int(mib.count), nil, &length, nil, 0) == 0, length > 0 else { return ([:], [:]) }

        // Leave room for an interface that comes up between the size and data reads.
        var records = [ifmibdata](repeating: ifmibdata(), count: length / stride + 1)
        let result = records.withUnsafeMutableBytes { raw in
            length = raw.count
            return sysctl(&mib, u_int(mib.count), raw.baseAddress, &length, nil, 0)
        }
        guard result == 0 else { return ([:], [:]) }

        var incoming: [String: UInt64] = [:]
        var outgoing: [String: UInt64] = [:]
        for record in records.prefix(length / stride) {
            guard record.ifmd_flags & UInt32(IFF_UP | IFF_LOOPBACK) == UInt32(IFF_UP) else { continue }
            let name = withUnsafeBytes(of: record.ifmd_name) {
                String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self)
            }
            guard !name.isEmpty, !Self.skippedPrefixes.contains(where: name.hasPrefix) else { continue }
            incoming[name] = record.ifmd_data.ifi_ibytes
            outgoing[name] = record.ifmd_data.ifi_obytes
        }
        return (incoming, outgoing)
    }
}
