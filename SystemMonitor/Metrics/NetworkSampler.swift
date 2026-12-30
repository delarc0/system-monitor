import Darwin
import Foundation

/// NET_RT_IFLIST2 can truncate byte counters to 32 bits even though its fields
/// are UInt64. The link MIB returns full totals in a single array of fixed records.
final class NetworkSampler {
    typealias Counters = (in: [String: UInt64], out: [String: UInt64])

    private var downloadRate = RateCounter()
    private var uploadRate = RateCounter()
    private var downloadHistory: [Double] = []
    private var uploadHistory: [Double] = []

    func sample() -> NetworkSample {
        sample(readCounters(), now: Date())
    }

    func sample(_ counters: Counters?, now: Date) -> NetworkSample {
        // A failed read says nothing about traffic. Keep the last good baseline
        // so the next successful read measures the entire elapsed interval.
        let down = counters.flatMap { downloadRate.rate($0.in, now: now) }
        let up = counters.flatMap { uploadRate.rate($0.out, now: now) }
        if let down, let up {
            downloadHistory.pushToHistory(down)
            uploadHistory.pushToHistory(up)
        } else if counters != nil {
            downloadHistory.removeAll(keepingCapacity: true)
            uploadHistory.removeAll(keepingCapacity: true)
        }
        return NetworkSample(
            downloadBps: down,
            uploadBps: up,
            downloadHistory: downloadHistory,
            uploadHistory: uploadHistory
        )
    }

    /// Interfaces that would double-count or add noise: `utun` (VPN/Tailscale, where
    /// the same bytes already traverse the physical link), `awdl`/`llw` (AirDrop
    /// and low-latency WLAN), `anpi` (internal baseband link), plus the usual
    /// virtual and bridged families. Count VLANs and bonds at the physical ports.
    private static let skippedPrefixes = [
        "utun", "ipsec", "awdl", "llw", "anpi", "ap", "bridge", "gif", "stf", "feth", "vmenet", "vlan", "bond"
    ]

    func readCounters() -> Counters? {
        var mib: [Int32] = [CTL_NET, PF_LINK, NETLINK_GENERIC, IFMIB_IFALLDATA, 0, IFDATA_GENERAL]
        let stride = MemoryLayout<ifmibdata>.stride
        var length = 0
        guard sysctl(&mib, u_int(mib.count), nil, &length, nil, 0) == 0, length > 0 else { return nil }

        // Leave room for an interface that comes up between the size and data reads.
        var records = [ifmibdata](repeating: ifmibdata(), count: length / stride + 1)
        let result = records.withUnsafeMutableBytes { raw in
            length = raw.count
            return sysctl(&mib, u_int(mib.count), raw.baseAddress, &length, nil, 0)
        }
        guard result == 0, length > 0, length.isMultiple(of: stride) else { return nil }
        return Self.counters(in: records.prefix(length / stride))
    }

    static func counters(in records: ArraySlice<ifmibdata>) -> Counters {
        var incoming: [String: UInt64] = [:]
        var outgoing: [String: UInt64] = [:]
        for record in records {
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
