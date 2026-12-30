import Foundation
import XCTest
@testable import SystemMonitor

final class CodexTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_798_200_000)

    private func event(_ used: Double, minutes: Int = 10_080, id: String = "codex",
                       secondary: Bool = false, age: Double = 60, untilReset: Double = 3600) -> String {
        let timestamp = now.addingTimeInterval(-age).formatted(.iso8601)
        let reset = Int(now.timeIntervalSince1970 + untilReset)
        let week = #"{"used_percent":\#(used),"window_minutes":\#(minutes),"resets_at":\#(reset)}"#
        let short = #"{"used_percent":99,"window_minutes":300,"resets_at":\#(reset)}"#
        let limits = #"{"limit_id":"\#(id)","primary":\#(secondary ? short : week),"secondary":\#(secondary ? week : "null")}"#
        return #"{"timestamp":"\#(timestamp)","type":"event_msg","payload":{"type":"token_count","rate_limits":\#(limits)}}"#
    }

    func testWeeklyWindowCanBeInEitherSlot() throws {
        for secondary in [false, true] {
            let data = Data(event(37.5, secondary: secondary).utf8)
            let usage = try XCTUnwrap(CodexSampler.latest(in: data, now: now))
            XCTAssertEqual(usage.percent, 37.5)
            XCTAssertEqual(usage.resetAt, now.addingTimeInterval(3600))
            XCTAssertTrue(CodexSampler.isCurrent(usage, at: now))
            XCTAssertFalse(CodexSampler.isCurrent(usage, at: now.addingTimeInterval(3600)))
        }
    }

    func testDoesNotConfuseOtherLimitsOrSessionTextWithUsage() {
        for line in [event(101), event(-1), event(45, minutes: 300), event(42, id: "another-pool"),
                     event(56, age: -10), event(70, age: 86_400), event(70, untilReset: 0),
                     event(70, untilReset: 8 * 86_400),
                     event(44).replacingOccurrences(of: "event_msg", with: "response_item"),
                     event(44).replacingOccurrences(of: "token_count", with: "user_message")] {
            XCTAssertNil(CodexSampler.latest(in: Data(line.utf8), now: now))
        }
        let lines = [event(57), event(0), event(32, id: "other"), "{\"unfinished\""].joined(separator: "\n")
        XCTAssertEqual(CodexSampler.latest(in: Data(lines.utf8), now: now)?.percent, 0)
    }

    private func testFolder(in root: URL) throws -> URL {
        let calendar = Calendar(identifier: .gregorian)
        let folder = root.appending(path: String(format: "%04d/%02d/%02d", calendar.component(.year, from: now),
                                                calendar.component(.month, from: now), calendar.component(.day, from: now)))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    func testUsesEventTimeAcrossSessionsAndSkipsSymlinks() async throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appending(path: UUID().uuidString)
        let folder = try testFolder(in: root)
        defer { try? manager.removeItem(at: root) }
        let first = folder.appending(path: "rollout-one.jsonl")
        let second = folder.appending(path: "rollout-two.jsonl")
        try Data(event(73, age: 30).utf8).write(to: first)
        try Data(event(21, age: 120).utf8).write(to: second)
        try manager.setAttributes([.modificationDate: now.addingTimeInterval(-15)], ofItemAtPath: first.path)
        try manager.setAttributes([.modificationDate: now], ofItemAtPath: second.path)
        let ignored = root.appending(path: "ignore.jsonl")
        try Data(event(95, age: 1).utf8).write(to: ignored)
        try manager.setAttributes([.modificationDate: now], ofItemAtPath: ignored.path)
        try manager.createSymbolicLink(at: folder.appending(path: "rollout-link.jsonl"), withDestinationURL: ignored)
        let latest = await CodexSampler().sample(sessions: root, now: now)
        XCTAssertEqual(latest?.percent, 73)
    }

    func testReplacedOrTruncatedSessionCannotInheritUsage() async throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appending(path: UUID().uuidString)
        let folder = try testFolder(in: root)
        defer { try? manager.removeItem(at: root) }
        let file = folder.appending(path: "rollout-one.jsonl")
        let reader = CodexSampler()
        func write(_ text: String, replace: Bool = false) async throws -> Double? {
            try Data(text.utf8).write(to: file, options: replace ? .atomic : [])
            try manager.setAttributes([.modificationDate: now], ofItemAtPath: file.path)
            return await reader.sample(sessions: root, now: now)?.percent
        }

        let initial = try await write(event(63))
        XCTAssertEqual(initial, 63)
        let replaced = try await write(event(42), replace: true)
        XCTAssertEqual(replaced, 42, "same path, date and length but a new file")
        let rotated = try await write(String(repeating: "x", count: 70_000), replace: true)
        XCTAssertNil(rotated, "a larger replacement is not an append")
        let fresh = try await write(event(25))
        XCTAssertEqual(fresh, 25)
        let truncated = try await write("{}")
        XCTAssertNil(truncated)
    }

    func testBoundedTailAndCacheAcrossAppendsAndRemoval() async throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appending(path: UUID().uuidString)
        let folder = try testFolder(in: root)
        defer { try? manager.removeItem(at: root) }
        let file = folder.appending(path: "rollout-one.jsonl")
        let log = String(repeating: "x", count: 70_000)
        try Data((event(10) + "\n" + log + "\n").utf8).write(to: file)
        let reader = CodexSampler()
        let outsideTail = await reader.sample(sessions: root, now: now)
        XCTAssertNil(outsideTail)
        func append(_ line: String, modified: Double) throws {
            let handle = try FileHandle(forWritingTo: file)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: Data((line + "\n").utf8))
            try manager.setAttributes([.modificationDate: now.addingTimeInterval(modified)], ofItemAtPath: file.path)
        }
        try append(event(65), modified: -3)
        let updated = await reader.sample(sessions: root, now: now)
        XCTAssertEqual(updated?.percent, 65)
        try append(log, modified: -2)
        let retained = await reader.sample(sessions: root, now: now)
        XCTAssertEqual(retained?.percent, 65)
        try append(event(72, age: 1), modified: -1)
        let latest = await reader.sample(sessions: root, now: now)
        XCTAssertEqual(latest?.percent, 72)
        let expired = await reader.sample(sessions: root, now: now.addingTimeInterval(3600))
        XCTAssertNil(expired)
        try manager.removeItem(at: file)
        let removed = await reader.sample(sessions: root, now: now)
        XCTAssertNil(removed)
    }
}
