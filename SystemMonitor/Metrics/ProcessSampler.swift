import Foundation

/// Top-process sampler.
///
/// Shells out to `/bin/ps`. `proc_pid_rusage` would avoid the subprocess, but it
/// returns EPERM for processes owned by other users, which would silently drop
/// every root daemon (WindowServer, kernel_task, the Spotlight workers), the exact
/// rows you want when the machine is busy.
///
/// Raw executable names are close to useless in a list: a browser or editor shows
/// up as a dozen "… Helper (Renderer)" rows, and system work appears as bare daemon
/// names. Every row is therefore resolved to its owning application bundle and
/// aggregated by bundle path, so all of Code's helpers collapse into one
/// "Visual Studio Code" row carrying the summed cost.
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
        var rssKB: Double
        let app: ResolvedApp
        let path: String
        var count: Int
    }

    /// Nil when `ps` failed, so the panel keeps its last rows instead of going blank.
    func sampleTops(count: Int = 5) async -> TopProcesses? {
        // LC_ALL=C: under a Swedish locale `ps` prints 145,6, which no number parser accepts.
        guard let data = await runProcess(
            "/bin/ps", ["-Awwxo", "%cpu=,rss=,comm="], environment: ["LC_ALL": "C"], timeout: 5
        ), !Task.isCancelled else { return nil }
        return summarize(Self.parseRows(String(decoding: data, as: UTF8.self)), count: count)
    }

    func summarize(_ rows: [ProcessRow], count: Int) -> TopProcesses? {
        guard !rows.isEmpty else { return nil }
        var current: [String: ResolvedApp] = [:]
        var aggregate: [String: Aggregate] = [:]
        for row in rows {
            let path = row.executablePath
            let app = current[path] ?? resolvedCache[path] ?? resolve(path)
            current[path] = app
            // Copies can share a Finder name but have different reveal targets.
            let key = app.key
            aggregate[key, default: Aggregate(cpu: 0, rssKB: 0, app: app, path: path, count: 0)].cpu += row.cpu
            aggregate[key]?.rssKB += row.rssKB
            aggregate[key]?.count += 1
        }
        resolvedCache = current

        func entries(by metric: (Aggregate) -> Double, prefix: String) -> [ProcessEntry] {
            aggregate
                .filter { metric($0.value) > 0 }
                .sorted {
                    let a = metric($0.value), b = metric($1.value)
                    return a == b ? $0.key < $1.key : a > b
                }
                .prefix(max(0, count))
                .map { key, value in
                    ProcessEntry(
                        id: "\(prefix)-\(key)",
                        name: value.app.name,
                        cpu: value.cpu,
                        memoryGB: value.rssKB / 1024 / 1024,
                        bundlePath: value.app.bundlePath,
                        executablePath: value.path,
                        instances: value.count
                    )
                }
        }

        return TopProcesses(
            cpu: entries(by: { $0.cpu }, prefix: "cpu"),
            memory: entries(by: { $0.rssKB / 1024 / 1024 }, prefix: "mem")
        )
    }

    // MARK: - Name resolution

    /// A handful of system processes whose human name is Apple's own product
    /// name. Deliberately short: anything not listed keeps its real executable
    /// name rather than a label we made up.
    private static let systemNames: [String: String] = [
        "WindowServer": "Window Server",
        "backupd": "Time Machine",
        "backupd-helper": "Time Machine",
        "bird": "iCloud",
        "cloudd": "iCloud",
        "coreaudiod": "Core Audio",
        "corespotlightd": "Spotlight",
        "mds": "Spotlight",
        "mds_stores": "Spotlight",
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

    // MARK: - ps

    struct ProcessRow {
        let executablePath: String
        let cpu: Double
        let rssKB: Double
    }

    /// `%cpu` and `rss` come first so the remainder of the line, which can contain
    /// spaces ("…/Code Helper (Renderer)"), is the full command path.
    static func parseRows(_ output: String) -> [ProcessRow] {
        var rows: [ProcessRow] = []
        for line in output.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard let cpuEnd = trimmed.firstIndex(of: " ") else { continue }
            let afterCPU = trimmed[cpuEnd...].drop(while: { $0 == " " })
            guard let rssEnd = afterCPU.firstIndex(of: " ") else { continue }
            let path = String(afterCPU[rssEnd...].drop(while: { $0 == " " }))

            guard let cpu = Double(trimmed[..<cpuEnd]), cpu.isFinite, cpu >= 0,
                  let rss = Double(afterCPU[..<rssEnd]), rss.isFinite, rss >= 0, !path.isEmpty else { continue }
            // The `ps` we just spawned is always in its own output.
            if path == "/bin/ps" { continue }
            rows.append(ProcessRow(executablePath: path, cpu: cpu, rssKB: rss))
        }
        return rows
    }
}
