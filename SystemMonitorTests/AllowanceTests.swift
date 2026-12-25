import XCTest
@testable import SystemMonitor

final class AllowanceTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_794_063_600)

    private func config(_ account: String, percent: Double = 60, timestamp: Int64 = 1_794_063_600_000) throws -> ClaudeSampler.Config {
        let json = """
        {"oauthAccount":{"accountUuid":"\(account)"},"cachedUsageUtilization":{
         "fetchedAtMs":\(timestamp),"accountUuid":"\(account)",
         "utilization":{"seven_day":{"utilization":\(percent),"resets_at":"2026-11-11T15:00:00Z"}}}}
        """
        return try XCTUnwrap(ClaudeSampler.parseSaved(Data(json.utf8)))
    }

    func testRejectsMissingIdentityAndInvalidValues() throws {
        let anonymous = """
        {"cachedUsageUtilization":{"fetchedAtMs":1794063600000,"utilization":{"seven_day":{"utilization":7}}}}
        """
        XCTAssertNil(ClaudeSampler.parseSaved(Data(anonymous.utf8))?.usage(now: now))
        XCTAssertNil(try config("").usage(now: now))
        XCTAssertNil(try config("a", timestamp: 9_999_999_999_999).usage(now: now))
        XCTAssertNil(try config("a", timestamp: 0).usage(now: now))
        for value in [-1.0, 100.1, 999] {
            XCTAssertNil(try config("a", percent: value).usage(now: now))
            XCTAssertNil(ClaudeSampler.parse("Current week (all models): \(value)% used", now: now))
        }
        XCTAssertEqual(try config("a", percent: 0).usage(now: now)?.percent, 0)
    }

    func testWeeklyResetAndAccountChangeInvalidateHeldReading() throws {
        var state = ClaudeAllowance(startedAt: now)
        let current = try config("a")
        let held = try XCTUnwrap(state.updated(current: nil, config: current, now: now))
        let reset = try XCTUnwrap(held.resetAt)
        XCTAssertEqual(try XCTUnwrap(held.weekElapsed(at: now.addingTimeInterval(86_400))), 4.0 / 7, accuracy: 0.001)
        XCTAssertNotNil(state.updated(current: held, config: current, now: reset.addingTimeInterval(-1)))
        XCTAssertNil(state.updated(current: held, config: current, now: reset))
        let changed = try config("b", percent: 10)
        XCTAssertEqual(state.updated(current: held, config: changed, now: now)?.percent, 10)
        XCTAssertNil(state.updated(current: held, config: nil, now: now))
    }

    func testCLIHandlesDecimalsJanuaryAndUnknownResets() throws {
        let date = try Date.ISO8601FormatStyle().parse("2026-12-30T00:00:00Z")
        let line = "Current week (all models): 72.5% used · resets Jan 2 at 4:30pm (Europe/Stockholm)\r\n"
        let usage = try XCTUnwrap(ClaudeSampler.parse(line, now: date))
        XCTAssertEqual(usage.percent, 72.5)
        XCTAssertEqual(usage.resetAt, try Date.ISO8601FormatStyle().parse("2027-01-02T15:30:00Z"))
        let reset = try XCTUnwrap(usage.resetAt)
        XCTAssertNil(ClaudeSampler.parse(line, now: reset.addingTimeInterval(1)))
        XCTAssertNil(ClaudeSampler.parse("Current week (all models): 99% used · resets Dec 31 at 4pm (UTC)", now: reset))
        let noReset = try XCTUnwrap(ClaudeSampler.parse("Current week (all models): 55% used", now: now))
        XCTAssertFalse(noReset.isExpired(at: now))
        XCTAssertTrue(noReset.isExpired(at: now.addingTimeInterval(ClaudeUsage.staleAfter)))
    }

    func testSavedReadingAndRetryCadenceBoundExpensiveFallback() throws {
        var state = ClaudeAllowance(startedAt: now)
        let reading = try config("a").usage(now: now)
        func due(_ seconds: TimeInterval, open: Bool = false, usage: ClaudeUsage? = nil) -> Bool {
            state.shouldFetch(usage: usage, panelOpen: open, now: now.addingTimeInterval(seconds))
        }
        XCTAssertFalse(due(0))
        XCTAssertTrue(due(30))
        XCTAssertFalse(due(899, open: true, usage: reading))
        XCTAssertTrue(due(900, usage: reading))
        state.attemptedAt = now
        XCTAssertFalse(due(299, open: true))
        XCTAssertTrue(due(300, open: true))
        XCTAssertFalse(due(1799))
        XCTAssertTrue(due(1800))
    }
}
