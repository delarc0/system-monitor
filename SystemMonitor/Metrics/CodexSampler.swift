import Foundation

/// Codex writes limit snapshots alongside other session events. Keep only the
/// weekly reading, never session text. No login, network request or CLI process.
actor CodexSampler {
    private struct File: Equatable {
        let url: URL
        let modified: Date
        let identifier: UInt64?
        let size: Int
    }

    private struct Reading {
        let file: File
        let usage: WeeklyUsage?
    }
    private var cache: [URL: Reading] = [:]
    private static let tailSize = 64 * 1024
    private static let maxAge: TimeInterval = 86_400

    func sample(sessions: URL? = nil, now: Date = Date()) -> WeeklyUsage? {
        let home = ProcessInfo.processInfo.environment["CODEX_HOME"] ?? NSHomeDirectory() + "/.codex"
        let root = sessions ?? URL(fileURLWithPath: home).appending(path: "sessions")
        var next: [URL: Reading] = [:]
        for file in recentFiles(in: root, now: now) {
            // A session path can be reused after rotation, even with the same timestamp.
            let prior = cache[file.url].flatMap {
                file.identifier != nil && file.identifier == $0.file.identifier ? $0 : nil
            }
            if prior?.file == file {
                next[file.url] = prior
            } else {
                // A long tool result can push the previous event past the read limit.
                let fallback = prior.flatMap { file.size > max($0.file.size, Self.tailSize) ? $0.usage : nil }
                let usage = Self.readTail(file.url, now: now) ?? fallback
                next[file.url] = Reading(file: file, usage: usage)
            }
        }
        cache = next
        return cache.values.compactMap(\.usage)
            .filter { Self.isCurrent($0, at: now) }
            .max { $0.readAt < $1.readAt }
    }

    static func isCurrent(_ usage: WeeklyUsage, at now: Date) -> Bool {
        !usage.isExpired(at: now) && now.timeIntervalSince(usage.readAt) < maxAge
    }

    // A resumed thread can live in an earlier day's directory. Bound both
    // discovery and reads, even on Macs with years of session history.
    private func recentFiles(in root: URL, now: Date) -> [File] {
        let manager = FileManager.default
        guard manager.fileExists(atPath: root.path) else { return [] }
        let calendar = Calendar(identifier: .gregorian)
        let keys: Set<URLResourceKey> = [
            .contentModificationDateKey, .isRegularFileKey, .isSymbolicLinkKey, .fileIdentifierKey, .fileSizeKey
        ]
        var files: [File] = []
        for offset in 0...7 {
            guard let date = calendar.date(byAdding: .day, value: -offset, to: now) else { continue }
            let folder = String(format: "%04d/%02d/%02d", calendar.component(.year, from: date),
                                calendar.component(.month, from: date), calendar.component(.day, from: date))
            let urls = try? manager.contentsOfDirectory(at: root.appending(path: folder), includingPropertiesForKeys: Array(keys))
            for url in urls ?? [] where url.lastPathComponent.hasPrefix("rollout-") && url.pathExtension == "jsonl" {
                guard let info = try? url.resourceValues(forKeys: keys), info.isRegularFile == true,
                      info.isSymbolicLink == false, let modified = info.contentModificationDate, let size = info.fileSize,
                      now.timeIntervalSince(modified) < Self.maxAge else { continue }
                files.append(File(url: url, modified: modified, identifier: info.fileIdentifier, size: size))
            }
        }
        return Array(files.sorted { $0.modified > $1.modified }.prefix(4))
    }

    private static func readTail(_ url: URL, now: Date) -> WeeklyUsage? {
        guard let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        guard let size = try? file.seekToEnd() else { return nil }
        let offset = size - min(size, UInt64(tailSize))
        do {
            try file.seek(toOffset: offset)
            guard var data = try file.read(upToCount: tailSize) else { return nil }
            if offset > 0 {
                guard let newline = data.firstIndex(of: 10) else { return nil }
                data.removeSubrange(...newline)
            }
            return latest(in: data, now: now)
        } catch { return nil }
    }

    private struct Event: Decodable {
        let type: String
        let timestamp: String
        let payload: Payload
        struct Payload: Decodable {
            let type: String
            let rateLimits: Limits
        }
        struct Limits: Decodable {
            let limitId: String?
            let primary, secondary: Window?
        }
        struct Window: Decodable {
            let windowMinutes: Int?
            let usedPercent, resetsAt: Double?
        }
    }

    static func latest(in data: Data, now: Date) -> WeeklyUsage? {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let marker = Data(#""token_count""#.utf8)
        for line in data.split(separator: 10).reversed() where line.range(of: marker) != nil {
            guard let event = try? decoder.decode(Event.self, from: line),
                  event.type == "event_msg", event.payload.type == "token_count" else { continue }
            let limits = event.payload.rateLimits
            guard limits.limitId == "codex" || limits.limitId == nil,
                  let week = [limits.primary, limits.secondary].compactMap({ $0 }).first(where: { $0.windowMinutes == 10_080 }),
                  let percent = week.usedPercent, (0...100).contains(percent), let epoch = week.resetsAt,
                  let readAt = (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(event.timestamp))
                    ?? (try? Date.ISO8601FormatStyle().parse(event.timestamp)),
                  (0..<maxAge).contains(now.timeIntervalSince(readAt)) else { continue }
            let reset = Date(timeIntervalSince1970: epoch)
            guard reset > now, reset.timeIntervalSince(readAt) <= WeeklyUsage.week + 1 else { continue }
            return WeeklyUsage(percent: percent, resets: WeeklyUsage.resetText(reset, zone: .current), resetAt: reset, readAt: readAt)
        }
        return nil
    }
}
