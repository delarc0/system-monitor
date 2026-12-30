import XCTest
@testable import SystemMonitor

/// The logic a UI screenshot cannot prove, and where a wrong number would hide.
final class LogicTests: XCTestCase {
    func testNiceCeilingNeverBelowPeak() {
        var peak = 1.0
        while peak < 1e13 {
            XCTAssertGreaterThanOrEqual(niceByteCeiling(peak), peak, "peak \(peak)")
            peak *= 1.37
        }
        for exact: Double in [1024, 1_048_576, 2 * 1_048_576, 5 * 1_073_741_824] {
            XCTAssertGreaterThanOrEqual(niceByteCeiling(exact), exact)
        }
    }

    func testRateCounterIgnoresMembershipChangesAndGaps() {
        var counter = RateCounter()
        let t0 = Date()
        func rate(_ seconds: Double, _ counters: [String: UInt64]) -> Double? {
            counter.rate(counters, now: t0.addingTimeInterval(seconds))
        }

        XCTAssertNil(rate(0, ["en0": 1000]), "first read has no baseline")
        XCTAssertEqual(rate(2, ["en0": 3000]), 1000)
        XCTAssertEqual(
            rate(4, ["en0": 5000, "en7": 900_000_000_000]), 1000,
            "an interface coming up with old bytes only sets a baseline, it is not a burst"
        )
        XCTAssertEqual(rate(6, ["en0": 5000, "en7": 100]), 0, "a restarted counter reads as idle, never underflows")
        XCTAssertNil(rate(60, ["en0": 9_000_000]), "a long gap means the Mac slept")
    }

    func testMemoryUsedExcludesFileCacheAndCannotUnderflow() {
        XCTAssertEqual(MemorySampler.usedPages(internal: 100, purgeable: 10, wired: 20, compressed: 5), 115)
        XCTAssertEqual(MemorySampler.usedPages(internal: 5, purgeable: 10, wired: 20, compressed: 5), 25)
    }

    func testProcessCPUUsesOneCoreAndResetsOnPIDReuse() {
        typealias Counter = ProcessSampler.Counter
        var info = rusage_info_v2()
        info.ri_proc_start_abstime = 100
        info.ri_user_time = 250
        let previous = Counter(info)
        info.ri_system_time = 300
        let now = Counter(info)
        XCTAssertEqual(now.cpu(since: previous, baselineTicks: 220, elapsedTicks: 200), 150)
        XCTAssertEqual(now.cpu(since: previous, baselineTicks: 220, elapsedTicks: 0), 0)
        XCTAssertEqual(now.cpu(since: nil, baselineTicks: 220, elapsedTicks: 200), 0)
        XCTAssertEqual(previous.cpu(since: now, baselineTicks: 220, elapsedTicks: 200), 0)
        info.ri_proc_start_abstime = 200
        info.ri_user_time += 100
        let reused = Counter(info)
        XCTAssertEqual(reused.cpu(since: now, baselineTicks: 220, elapsedTicks: 200), 0)
    }

    func testOnlyNewProcessesCanUseTheirEntireLifetimeWithinASample() {
        var info = rusage_info_v2()
        info.ri_proc_start_abstime = 100
        info.ri_user_time = 150
        let old = ProcessSampler.Counter(info)
        info.ri_proc_start_abstime = 250
        info.ri_user_time = 60
        let new = ProcessSampler.Counter(info)

        XCTAssertEqual(old.cpu(since: nil, baselineTicks: 200, elapsedTicks: 400), 0)
        XCTAssertEqual(new.cpu(since: nil, baselineTicks: 200, elapsedTicks: 400), 15)
        XCTAssertEqual(new.cpu(since: old, baselineTicks: 200, elapsedTicks: 400), 15)
        XCTAssertEqual(new.cpu(since: nil, baselineTicks: 200, elapsedTicks: 0), 0)
    }

    func testWeeklyUsageParsesRealOutputAndNeverInventsZero() throws {
        let formatter = ISO8601DateFormatter()
        let now = try XCTUnwrap(formatter.date(from: "2026-11-07T15:00:00Z"))
        let output = """
            You are currently using your subscription to power your Claude Code usage

            Current week (all models): 57% used · resets Nov 11 at 4pm (Europe/Stockholm)
            Current week (Fable): 30% used · resets Nov 11 at 3:59pm (Europe/Stockholm)
            """.split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .joined(separator: "\n")

        let usage = try XCTUnwrap(ClaudeSampler.parse(output, now: now))
        XCTAssertEqual(usage.percent, 57, "all models, not the first percent it finds")
        XCTAssertEqual(usage.resets, "Nov 11 at 4pm")
        XCTAssertEqual(try XCTUnwrap(usage.weekElapsed(at: usage.readAt)), 3.0 / 7, accuracy: 0.001)

        XCTAssertNil(ClaudeSampler.parse("Total cost: $0.0000", now: now), "other output is no data, not 0%")
        let oddDate = ClaudeSampler.parse("Current week (all models): 10% used · resets soon", now: now)
        XCTAssertEqual(oddDate?.percent, 10)
        XCTAssertNil(oddDate?.weekElapsed(at: now), "an unreadable reset only hides the pace")
    }

    func testSavedWeeklyUsageParsesRealShapeAndNeverInventsZero() throws {
        // 2026-11-07T15:00:00Z, four days before the reset.
        let config = """
            {"numStartups": 1, "oauthAccount": {"accountUuid": "x"}, "cachedUsageUtilization": {
             "fetchedAtMs": 1794063600000, "accountUuid": "x",
             "utilization": {"five_hour": null, "seven_day": {"utilization": 60,
             "resets_at": "2026-11-11T15:00:00.520382+00:00", "limit_dollars": null}, "seven_day_opus": null}}}
            """
        let zone = try XCTUnwrap(TimeZone(identifier: "Europe/Stockholm"))
        let now = Date(timeIntervalSince1970: 1_794_063_660)
        let usage = try XCTUnwrap(ClaudeSampler.parseSaved(Data(config.utf8))?.usage(zone: zone, now: now))
        XCTAssertEqual(usage.percent, 60)
        XCTAssertEqual(usage.resets, "Nov 11 at 4pm", "worded like /usage")
        XCTAssertEqual(try XCTUnwrap(usage.weekElapsed(at: usage.readAt)), 3.0 / 7, accuracy: 0.001)
        XCTAssertEqual(usage.readAt, Date(timeIntervalSince1970: 1_794_063_600))

        for missing in ["{}", "not json", #"{"cachedUsageUtilization": {"fetchedAtMs": 1, "utilization": {"seven_day": null}}}"#] {
            XCTAssertNil(ClaudeSampler.parseSaved(Data(missing.utf8))?.usage(), missing)
        }

        let otherAccount = config.replacingOccurrences(of: #""oauthAccount": {"accountUuid": "x"}"#, with: #""oauthAccount": {"accountUuid": "y"}"#)
        XCTAssertNil(ClaudeSampler.parseSaved(Data(otherAccount.utf8))?.usage(now: now), "someone else's usage after a login switch")
        let afterReset = now.addingTimeInterval(5 * 86_400)
        XCTAssertNil(ClaudeSampler.parseSaved(Data(config.utf8))?.usage(now: afterReset), "last week's number")
    }
}
