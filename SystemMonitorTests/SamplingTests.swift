import Darwin
import XCTest
@testable import SystemMonitor

final class SamplingTests: XCTestCase {
    func testCombinedCPUTicksHandleWrapAndUnchangedReadings() {
        let start = host_cpu_load_info(cpu_ticks: (.max - 1, 25, .max - 4, 3))
        let end = host_cpu_load_info(cpu_ticks: (0, 27, 0, 4))
        XCTAssertEqual(CPUSampler.usage(from: start, to: end), 50)
        XCTAssertNil(CPUSampler.usage(from: end, to: end))
    }

    func testHostSendRightsStayBounded() throws {
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        func references() -> UInt32 {
            var count: mach_port_urefs_t = 0
            XCTAssertEqual(mach_port_get_refs(mach_task_self_, host, mach_port_right_t(MACH_PORT_RIGHT_SEND), &count), KERN_SUCCESS)
            return count
        }

        let cpu = CPUSampler(), memory = MemorySampler()
        XCTAssertNil(cpu.sample())
        let first = try XCTUnwrap(memory.sample())
        XCTAssertEqual(first.totalGB * 1_073_741_824, Double(ProcessInfo.processInfo.physicalMemory))
        let before = references()
        for _ in 0..<100 {
            _ = cpu.sample()
            _ = memory.sample()
        }
        // Other threads in the host may also acquire a port while this test runs.
        XCTAssertLessThanOrEqual(references(), before + 3)
    }

    func testDiskUsesFinderUnitsAndOnlyAlertsBelowTenPercentFree() throws {
        let disk = DiskSampler().sample()
        let root = try URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeTotalCapacityKey])
        XCTAssertEqual(disk.totalGB, Double(try XCTUnwrap(root.volumeTotalCapacity)) / 1e9)
        var sample = DiskSample(totalGB: 100, freeGB: 10, percent: 90, readBps: 0, writeBps: 0)
        XCTAssertFalse(sample.isLow)
        sample.freeGB = 9.99
        XCTAssertTrue(sample.isLow)
    }

    func testDiskImagesAreExcludedButPhysicalDrivesRemain() {
        XCTAssertTrue(DiskSampler.isVirtualDevice(["Physical Interconnect": "Virtual Interface"]))
        XCTAssertFalse(DiskSampler.isVirtualDevice(["Physical Interconnect": "Apple Fabric"]))
        XCTAssertFalse(DiskSampler.isVirtualDevice(["Physical Interconnect": "USB"]))
        XCTAssertFalse(DiskSampler.isVirtualDevice(nil))
    }

    func testVLANAndBondTrafficCountsOnceAtPhysicalPorts() {
        func port(_ name: String, _ bytes: UInt64) -> ifmibdata {
            var record = ifmibdata()
            withUnsafeMutableBytes(of: &record.ifmd_name) { $0.copyBytes(from: name.utf8) }
            record.ifmd_flags = UInt32(IFF_UP)
            record.ifmd_data.ifi_ibytes = bytes
            record.ifmd_data.ifi_obytes = 2 * bytes
            return record
        }
        let counters = NetworkSampler.counters(in: [
            port("en0", 100), port("en1", 200), port("bond0", 300), port("vlan42", 300)
        ])
        XCTAssertEqual(counters.in, ["en0": 100, "en1": 200])
        XCTAssertEqual(counters.out, ["en0": 200, "en1": 400])
    }

    func testNetworkTotalsMatchNetstatAcrossFourGiB() async throws {
        let network = NetworkSampler()
        let before = try XCTUnwrap(network.readCounters())
        let data = await runProcess("/usr/bin/env", ["LC_ALL=C", "/usr/sbin/netstat", "-ibn"], timeout: 5)
        let after = try XCTUnwrap(network.readCounters())
        let output = String(decoding: try XCTUnwrap(data), as: UTF8.self)
        var checked = 0
        for line in output.split(separator: "\n") {
            let fields = line.split(whereSeparator: \.isWhitespace)
            guard fields.count == 11, fields[2].hasPrefix("<Link#"), fields[0].hasPrefix("en"),
                  !fields[0].hasSuffix("*"), let bytes = UInt64(fields[6]), bytes > UInt32.max else { continue }
            let name = String(fields[0])
            let start = try XCTUnwrap(before.in[name])
            let end = try XCTUnwrap(after.in[name])
            guard end >= start else { continue } // link reset
            XCTAssertLessThanOrEqual(start, bytes)
            XCTAssertGreaterThanOrEqual(end, bytes)
            checked += 1
        }
        if checked == 0 { throw XCTSkip("No active Ethernet/Wi-Fi port has received 4 GiB yet") }
    }

    func testFailedNetworkReadLeavesLastGoodBaselineIntact() {
        let network = NetworkSampler()
        let now = Date()
        func tick(_ seconds: TimeInterval, _ bytes: UInt64?) -> NetworkSample {
            network.sample(bytes.map { (["en0": $0], ["en0": 2 * $0]) }, now: now.addingTimeInterval(seconds))
        }
        XCTAssertNil(tick(0, 100).downloadBps)
        XCTAssertEqual(tick(2, 300).downloadBps, 100)
        let missed = tick(4, nil)
        XCTAssertNil(missed.downloadBps)
        XCTAssertNil(missed.uploadBps)
        XCTAssertEqual(missed.downloadHistory, [100])
        let recovered = tick(6, 700)
        XCTAssertEqual(recovered.downloadBps, 100)
        XCTAssertEqual(recovered.uploadBps, 200)
        XCTAssertEqual(tick(8, 700).downloadBps, 0)
        XCTAssertTrue(tick(40, 800).downloadHistory.isEmpty)
    }

    func testSustainedTransferCrossingFourGiBAndCounterReset() {
        var counter = RateCounter()
        let now = Date()
        for i in 0...8 {
            let bytes = UInt64(i) * 2_097_152_000
            let rate = counter.rate(["en0": bytes], now: now.addingTimeInterval(Double(i * 2)))
            if i > 0 { XCTAssertEqual(rate, 1_048_576_000) }
        }
        XCTAssertEqual(counter.rate(["en0": 1], now: now.addingTimeInterval(18)), 0)
        XCTAssertNil(counter.rate(["en0": 2], now: now.addingTimeInterval(-1)))
    }

    func testHistoryCursorSnapsToSamplesAndIgnoresUncollectedTime() {
        var history = MetricHistory()
        let width: CGFloat = 210
        XCTAssertNil(history.offset(at: width, width: width))
        history.cpu = [52, 48, 41]
        // Sixty equal 3.5 pt bars. The three recorded slots occupy 199.5 through 210.
        XCTAssertNil(history.offset(at: 199.49, width: width))
        XCTAssertEqual(history.offset(at: 199.5, width: width), 2)
        XCTAssertEqual(history.offset(at: 202.99, width: width), 2)
        XCTAssertEqual(history.offset(at: 203, width: width), 1)
        XCTAssertEqual(history.offset(at: width, width: width), 0)
        XCTAssertNil(history.offset(at: 1, width: 0))
        XCTAssertNil(history.offset(at: .nan, width: width))
        XCTAssertNil(history.offset(at: width + 1, width: width))
    }

    func testAllBarsShareTheSameTimeEvenWhenGPUStartedLater() throws {
        var history = MetricHistory()
        history.cpu = (1...60).map(Double.init)
        history.memory = history.cpu.map { $0 + 5 }
        history.gpu = [0, 100]
        for index in 0..<60 {
            let offset = try XCTUnwrap(history.offset(at: (CGFloat(index) + 0.5) * 3.5, width: 210))
            XCTAssertEqual(history.cpu.reading(ticksAgo: offset), Double(index + 1))
            XCTAssertEqual(history.memory.reading(ticksAgo: offset), Double(index + 6))
            if index < 58 { XCTAssertNil(history.gpu.reading(ticksAgo: offset)) }
        }
        XCTAssertEqual(history.gpu.reading(ticksAgo: 1), 0)
        XCTAssertEqual(history.gpu.reading(ticksAgo: 0), 100)
    }

    func testFirstSampleHasOnePointAtTheLiveEdge() {
        XCTAssertTrue(tracePoints([], width: 120) { CGFloat($0) }.isEmpty)
        let point = tracePoints([42], width: 120) { CGFloat($0) }
        XCTAssertEqual(point, [CGPoint(x: 120, y: 42)])
    }

    func testBoundedRightAlignedHistoryAndExactChartCeilings() {
        var history: [Double] = []
        history.pushToHistory(12)
        history.pushToHistory(16)
        let points = tracePoints(history, width: 59) { CGFloat($0) }
        XCTAssertEqual(points.map(\.x), [58, 59])
        XCTAssertEqual(points.map(\.y), [12, 16])
        for x in 0...100 { history.pushToHistory(Double(x)) }
        XCTAssertEqual(history.count, MetricHistory.capacity)
        XCTAssertEqual(history.first, 41)
        for peak: Double in [1024 * 100, 1_048_576, 2 * 1_048_576, 5 * 1_073_741_824] {
            XCTAssertEqual(niceByteCeiling(peak), peak)
        }
    }

    func testProcessMemoryUsesPhysicalFootprintInsteadOfResidentSize() {
        var info = rusage_info_v2()
        info.ri_resident_size = 64 * 1024 * 1024
        info.ri_phys_footprint = 3 * 1024 * 1024 * 1024
        XCTAssertEqual(ProcessSampler.Counter(info).footprintGB, 3)
    }

    func testGroupingCombinesHelpersButKeepsDifferentAppsWithSameNameSeparate() async throws {
        XCTAssertFalse(ProcessSampler.canReadMetadata("/Users/example/Documents/Editor.app"))
        XCTAssertFalse(ProcessSampler.canReadMetadata("/Volumes/Work/Editor.app"))
        XCTAssertTrue(ProcessSampler.canReadMetadata("/Applications/Editor.app"))
        let rows: [ProcessSampler.ProcessRow] = [
            .init(executablePath: "/A/Editor.app/Contents/MacOS/Editor", cpu: 50, footprintGB: 0.5),
            .init(executablePath: "/A/Editor.app/Contents/Frameworks/Code Helper.app/Contents/MacOS/Code Helper", cpu: 20, footprintGB: 0.5),
            .init(executablePath: "/B/Editor.app/Contents/MacOS/Editor", cpu: 60, footprintGB: 2),
            .init(executablePath: "/usr/libexec/mdworker_shared", cpu: 2, footprintGB: 0.125),
            .init(executablePath: "/usr/libexec/mdworker", cpu: 3, footprintGB: 0.125)
        ]
        let tops = await ProcessSampler().summarize(rows, count: 5, logicalCPUs: 4, overall: 40)
        let result = try XCTUnwrap(tops)
        XCTAssertEqual(result.cpu.map(\.cpuTenths), [175, 150, 13])
        XCTAssertEqual(result.cpu.map(\.instances), [2, 1, 2])
        XCTAssertEqual(result.cpu.first?.bundlePath, "/A/Editor.app")
        XCTAssertEqual(result.memory.first?.bundlePath, "/B/Editor.app")
        XCTAssertEqual(result.memory.first?.memoryGB, 2)
        XCTAssertEqual(result.cpu.first?.memoryGB, 1)
        XCTAssertEqual(result.memory.first?.cpuTenths, 150)
        XCTAssertEqual(Set(result.cpu.map(\.id)).count, 3)
    }

    func testCPUUsesWholeMacAndOtherIncludesUnlistedAppsAndSystemWork() async throws {
        let rows: [ProcessSampler.ProcessRow] = [
            .init(executablePath: "/bin/Blender", cpu: 685.2, footprintGB: 0.5),
            .init(executablePath: "/bin/ANECompilerService", cpu: 97.6, footprintGB: 0.03),
            .init(executablePath: "/bin/Python", cpu: 88.1, footprintGB: 0.7),
            .init(executablePath: "/bin/Other", cpu: 22, footprintGB: 0.8)
        ]
        let result = await ProcessSampler().summarize(rows, count: 3, logicalCPUs: 18, overall: 57.12)
        let tops = try XCTUnwrap(result)
        XCTAssertEqual(tops.cpu.map(\.cpuText), ["38.1%", "5.4%", "4.9%"])
        XCTAssertEqual(tops.memory.first?.cpuText, "1.2%")
        XCTAssertEqual(tops.cpuBreakdown, """
            CPU across all cores
            Blender  38.1%
            ANECompilerService  5.4%
            Python  4.9%
            Other processes  8.7%
            Idle  42.9%
            """)
    }

    func testCPURoundingAndClockSkewCannotOverdrawTheMac() async throws {
        let rows = ["a", "b", "c"].map {
            ProcessSampler.ProcessRow(executablePath: "/bin/" + $0, cpu: 100, footprintGB: 1)
        }
        let sampler = ProcessSampler()
        for busy in [0.0, 0.1, 49.99, 99.95, 100.0] {
            let result = await sampler.summarize(rows, count: 3, logicalCPUs: 2, overall: busy)
            let tops = try XCTUnwrap(result)
            XCTAssertTrue(tops.cpu.allSatisfy { (0...1000).contains($0.cpuTenths) })
            let breakdown = try XCTUnwrap(tops.cpuBreakdown)
            let values = breakdown.split(separator: "\n").compactMap {
                Double($0.split(separator: " ").last!.dropLast())
            }
            XCTAssertEqual(values.count, 5)
            XCTAssertTrue(values.allSatisfy { $0 >= 0 })
            XCTAssertEqual(values.reduce(0, +), 100, accuracy: 0.00001)
        }
    }

    func testMissingHostSampleDoesNotInventIdleOrRenormalizeLightLoads() async throws {
        let rows = [ProcessSampler.ProcessRow(executablePath: "/bin/a", cpu: 100, footprintGB: 1)]
        let result = await ProcessSampler().summarize(rows, count: 3, logicalCPUs: 8, overall: nil)
        let tops = try XCTUnwrap(result)
        XCTAssertEqual(tops.cpu.first?.cpuText, "12.5%")
        XCTAssertNil(tops.cpuBreakdown)
    }

    func testNativeSamplerFindsItsOwnBundleAndFootprint() async throws {
        let path = Bundle.main.bundleURL.resolvingSymlinksInPath().path
        let tops = await ProcessSampler().sampleTops(count: .max)
        let host = try XCTUnwrap(tops?.memory.first { entry in
            guard let bundle = entry.bundlePath, bundle.hasSuffix("/System Monitor.app") else { return false }
            // libproc includes /private for temporary paths and Foundation may omit it.
            return URL(fileURLWithPath: bundle).resolvingSymlinksInPath().path == path
        })
        XCTAssertGreaterThan(host.memoryGB, 0)
        XCTAssertTrue((0...1000).contains(host.cpuTenths))
        XCTAssertNotNil(tops?.cpuBreakdown)
        XCTAssertGreaterThan(ProcessSampler.ticksPerSecond, 0)
    }

    func testCancellingProcessRunnerStopsTheCommand() async throws {
        let command = Task { await runProcess("/bin/sleep", ["5"], timeout: 10) }
        try await Task.sleep(for: .milliseconds(100))
        let cancelled = ContinuousClock.now
        command.cancel()
        let result = await command.value
        XCTAssertNil(result)
        XCTAssertLessThan(cancelled.duration(to: .now), .seconds(2))
    }

    func testProcessRunnerHandlesFullOutputFailuresAndTimeout() async throws {
        let bytes = await runProcess("/bin/dd", ["if=/dev/zero", "bs=1048576", "count=1"], timeout: 5)
        XCTAssertEqual(bytes?.count, 1_048_576)
        let missing = await runProcess("/nonexistent-sysmon-test", [], timeout: 1)
        let failed = await runProcess("/usr/bin/false", [], timeout: 1)
        let timedOut = await runProcess("/bin/sleep", ["5"], timeout: 0.1)
        XCTAssertNil(missing)
        XCTAssertNil(failed)
        XCTAssertNil(timedOut)
    }
}
