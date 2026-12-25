import Foundation

/// Claude Code saves usage locally. Only ask the CLI when that reading goes stale.
/// Neither format is documented. A miss means "no data", never 0%.
enum ClaudeSampler {
    /// A login item's PATH has none of these. Keep the symlink, since the target
    /// changes on updates. Recheck on each config read in case the CLI moved.
    static var binaryPath: String? {
        let paths = [
            NSHomeDirectory() + "/.local/bin/claude",
            "/opt/homebrew/bin/claude",
            "/usr/local/bin/claude"
        ]
        let extra = (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":")
            .filter { $0.hasPrefix("/") }.map { "\($0)/claude" }
        return (paths + extra).first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    static func fetch(_ binaryPath: String) async -> ClaudeUsage? {
        // Never run in a project or reuse a previous run's settings.
        let files = FileManager.default
        let directory = files.temporaryDirectory.appendingPathComponent("sysmon-\(UUID())")
        do {
            try files.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        } catch { return nil }
        defer { try? files.removeItem(at: directory) }

        guard let data = await runProcess(
            binaryPath,
            ["-p", "/usage", "--no-session-persistence", "--setting-sources", "", "--strict-mcp-config"],
            directory: directory,
            qos: .background,
            timeout: 120
        ) else { return nil }
        return parse(String(decoding: data, as: UTF8.self), now: Date())
    }

    /// Reads `Current week (all models): 57% used · resets Nov 11 at 4pm (Europe/Stockholm)`.
    static func parse(_ text: String, now: Date) -> ClaudeUsage? {
        guard let line = text.split(whereSeparator: \.isNewline).first(where: { $0.contains("Current week (all models)") }),
              let match = line.firstMatch(of: /Current week \(all models\):\s*([0-9]+(?:\.[0-9]+)?)% used/),
              let percent = Double(match.1), (0...100).contains(percent) else { return nil }

        guard let resets = line.firstMatch(of: /resets (.+?)(?: \((.+)\))?$/) else {
            return ClaudeUsage(percent: percent, resets: nil, resetAt: nil, readAt: now)
        }
        let when = String(resets.1)
        let zone = resets.2.flatMap { TimeZone(identifier: String($0)) }
        let reset = resetDate(when, zone: zone ?? .current, now: now)
        // A slow command can return the previous week just after the boundary.
        if let reset, reset <= now { return nil }
        return ClaudeUsage(percent: percent, resets: when, resetAt: reset, readAt: now)
    }

    /// CLI dates omit the year, including a January reset shown in December.
    private static func resetDate(_ text: String, zone: TimeZone, now: Date) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = zone
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let year = calendar.component(.year, from: now)
        for format in ["yyyy MMM d 'at' ha", "yyyy MMM d 'at' h:mma"] {
            formatter.dateFormat = format
            for y in (year - 1)...(year + 1) {
                if let date = formatter.date(from: "\(y) \(text)"),
                   abs(date.timeIntervalSince(now)) <= ClaudeUsage.week { return date }
            }
        }
        return nil
    }

    // MARK: - The saved reading

    struct Config: Decodable {
        let cachedUsageUtilization: Saved?
        let oauthAccount: Account?

        private enum CodingKeys: CodingKey { case oauthAccount, cachedUsageUtilization }

        init() {
            oauthAccount = nil
            cachedUsageUtilization = nil
        }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            oauthAccount = try values.decodeIfPresent(Account.self, forKey: .oauthAccount)
            // A change in the usage format must not look like a logout.
            cachedUsageUtilization = try? values.decode(Saved.self, forKey: .cachedUsageUtilization)
        }

        struct Account: Decodable {
            let accountUuid: String?
        }
        struct Saved: Decodable {
            let fetchedAtMs: Double
            let accountUuid: String?
            let utilization: Utilization
        }
        struct Utilization: Decodable {
            let sevenDay: Window?
        }
        struct Window: Decodable {
            let utilization: Double
            let resetsAt: String?
        }

        var account: String? {
            guard let id = oauthAccount?.accountUuid, !id.isEmpty else { return nil }
            return id
        }

        func usage(zone: TimeZone = .current, now: Date = Date()) -> ClaudeUsage? {
            guard let saved = cachedUsageUtilization, let account, saved.accountUuid == account,
                  let week = saved.utilization.sevenDay, (0...100).contains(week.utilization) else { return nil }
            let readAt = Date(timeIntervalSince1970: saved.fetchedAtMs / 1000)
            guard readAt <= now, now.timeIntervalSince(readAt) < ClaudeUsage.week else { return nil }
            let reset = week.resetsAt.flatMap { text in
                (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(text))
                    ?? (try? Date.ISO8601FormatStyle().parse(text.replacing(/\.\d+/, with: "")))
            }
            if let reset {
                guard reset > now, reset.timeIntervalSince(readAt) <= ClaudeUsage.week + 1 else { return nil }
            } else if now.timeIntervalSince(readAt) >= ClaudeUsage.maxAgeWithoutReset {
                // With no usable boundary we can't tell which week an old reading belongs to.
                return nil
            }
            return ClaudeUsage(
                percent: week.utilization,
                resets: reset.map { resetText($0, zone: zone) },
                resetAt: reset,
                readAt: readAt
            )
        }
    }

    static func readSaved() -> Config? {
        let directory = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"] ?? NSHomeDirectory()
        let url = URL(fileURLWithPath: directory).appendingPathComponent(".claude.json")
        do {
            return parseSaved(try Data(contentsOf: url))
        } catch CocoaError.fileReadNoSuchFile {
            return Config()
        } catch { return nil }
    }

    static func parseSaved(_ data: Data) -> Config? {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try? decoder.decode(Config.self, from: data)
    }

    /// Worded like `/usage`, so the row doesn't change depending on the source.
    private static func resetText(_ date: Date, zone: TimeZone) -> String {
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
}
