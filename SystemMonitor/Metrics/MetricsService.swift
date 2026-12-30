import Foundation
import SwiftUI

/// Sample the process list and the system together while the panel is open.
/// Only publishing the results needs to run on the main actor.
@MainActor
final class MetricsService: ObservableObject {
    static let shared = MetricsService()
    static let interval: TimeInterval = 2

    @Published private(set) var snapshot: Snapshot?
    @Published private(set) var processes: TopProcesses?
    @Published private(set) var claude: WeeklyUsage?
    @Published private(set) var codex: WeeklyUsage?

    private let system = SystemSampler()
    private let codexSampler = CodexSampler()
    private var loop: Task<Void, Never>?
    private var panelSampler: ProcessSampler?
    private var warmup: Task<Void, Never>?
    private var activity: NSObjectProtocol?

    private var checkingConfig = false
    private var lastCheck = Date.distantPast
    private var allowance = ClaudeAllowance()
    private var cliTask: Task<Void, Never>?

    func start() {
        guard loop == nil else { return }
        // An agent with no visible window is App Nap's first target. A napped timer can
        // overrun RateCounter's gap guard, and then every rate reads as a sleep.
        activity = ProcessInfo.processInfo.beginActivity(
            options: .userInitiatedAllowingIdleSystemSleep,
            reason: "Live system readings in the menu bar"
        )
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let panel = self.panelSampler
                async let reading = self.system.sample()
                let tops = await panel?.sampleTops(count: TopProcesses.visibleCount)
                if let snapshot = await reading { self.snapshot = snapshot }
                if let panel, panel === self.panelSampler {
                    self.processes = tops ?? TopProcesses()
                }
                self.refreshUsage()
                try? await Task.sleep(for: .seconds(Self.interval))
            }
        }
    }

    /// Get fresh rows on open without waiting for the next two-second tick.
    /// Join the shared clock only after the sampler has a baseline.
    func setPanelVisible(_ visible: Bool) {
        warmup?.cancel()
        warmup = nil
        panelSampler = nil
        processes = nil
        guard visible else { return }

        warmup = Task { [weak self] in
            let process = ProcessSampler()
            let tops = await process.sampleTops(count: TopProcesses.visibleCount)
            guard let self, !Task.isCancelled else { return }
            self.processes = tops ?? TopProcesses()
            self.panelSampler = process
            self.warmup = nil
        }
        refreshUsage(forceCheck: true)
    }

    func claudePreferenceChanged() {
        if AppPreferences.shared.allowClaudeCLI {
            refreshUsage(forceCheck: true)
        } else {
            cliTask?.cancel()
        }
    }

    private func refreshUsage(forceCheck: Bool = false) {
        let now = Date()
        if let codex, !CodexSampler.isCurrent(codex, at: now) {
            self.codex = nil
        }
        if claude?.isExpired(at: now) == true {
            claude = nil
            lastCheck = .distantPast
        }
        guard !checkingConfig, forceCheck || !(0..<30).contains(now.timeIntervalSince(lastCheck)) else { return }
        checkingConfig = true
        lastCheck = now
        Task {
            // Always finish the cheap read before deciding to start the heavy CLI.
            let (path, config) = await Task.detached(priority: .utility) {
                (ClaudeSampler.binaryPath, ClaudeSampler.readSaved())
            }.value
            codex = await codexSampler.sample()
            checkingConfig = false
            claude = allowance.updated(current: claude, config: config, now: Date())
            guard let path, cliTask == nil, allowance.shouldFetch(
                cliEnabled: AppPreferences.shared.allowClaudeCLI,
                usage: claude, panelOpen: panelSampler != nil || warmup != nil, now: Date()
            ) else { return }
            fetchClaudeUsage(path)
        }
    }

    private func fetchClaudeUsage(_ path: String) {
        let start = Date()
        allowance.attemptedAt = start
        let account = allowance.account
        cliTask = Task {
            defer {
                cliTask = nil
                if Task.isCancelled {
                    // A cancelled request doesn't count towards the retry limit. If the
                    // switch was turned back on during shutdown, the first refresh saw a busy CLI.
                    allowance.attemptedAt = nil
                    if AppPreferences.shared.allowClaudeCLI { refreshUsage(forceCheck: true) }
                }
            }
            guard !Task.isCancelled, let usage = await ClaudeSampler.fetch(path), !Task.isCancelled else { return }
            // The account or the saved value can change during a slow command.
            let latest = await Task.detached(priority: .utility) { ClaudeSampler.readSaved() }.value
            guard !Task.isCancelled else { return }
            let finished = Date()
            claude = allowance.updated(current: claude, config: latest, now: finished)
            if account == latest?.account, account == allowance.account, !usage.isExpired(at: finished),
               (claude?.readAt ?? .distantPast) < start {
                claude = usage
            }
        }
    }
}

/// Keep a successful reading through a failed refresh, but never across a reset or login change.
struct ClaudeAllowance {
    private(set) var account: String?
    var attemptedAt: Date?
    let startedAt: Date

    init(startedAt: Date = Date()) { self.startedAt = startedAt }

    mutating func updated(current: WeeklyUsage?, config: ClaudeSampler.Config?, now: Date) -> WeeklyUsage? {
        // A missing file or account is a logout. A failed read cannot establish either.
        guard let config else { return current?.isExpired(at: now) == false ? current : nil }
        let saved = config.usage(now: now)
        if account != config.account {
            account = config.account
            attemptedAt = nil
            return saved
        }
        guard let current, !current.isExpired(at: now) else { return saved }
        if let saved, saved.readAt > current.readAt { return saved }
        return current
    }

    func shouldFetch(cliEnabled: Bool, usage: WeeklyUsage?, panelOpen: Bool, now: Date) -> Bool {
        guard cliEnabled else { return false }
        if let usage, now.timeIntervalSince(usage.readAt) < WeeklyUsage.staleAfter { return false }
        // Leave the first 30 s at login alone, unless the user opened the panel.
        guard let attemptedAt else { return panelOpen || !(0..<30).contains(now.timeIntervalSince(startedAt)) }
        let retry: TimeInterval = panelOpen ? 5 * 60 : 30 * 60
        return !(0..<retry).contains(now.timeIntervalSince(attemptedAt))
    }
}

/// Keep filesystem and IOKit calls off the UI thread, including the once-a-minute
/// lookup of space available for important usage.
actor SystemSampler {
    private let cpu = CPUSampler()
    private let memory = MemorySampler()
    private let gpu = GPUSampler()
    private let disk = DiskSampler()
    private let network = NetworkSampler()
    private var history = MetricHistory()
    private var lastTick: Date?

    func sample() -> Snapshot? {
        let now = Date()
        let c = cpu.sample()
        let disk = disk.sample()
        let network = network.sample()
        defer { lastTick = now }
        // Prime all delta counters together. After sleep, start new traces
        // instead of joining measurements across the gap.
        guard let lastTick, (0...RateCounter.maxGap).contains(now.timeIntervalSince(lastTick)) else {
            history = MetricHistory()
            return nil
        }
        guard let c else { return nil }
        let m = memory.sample()
        let g = gpu.sample()
        history.cpu.pushToHistory(c.overall)
        if let m { history.memory.pushToHistory(m.percent) }
        else { history.memory.removeAll(keepingCapacity: true) }
        if let utilization = g.utilization { history.gpu.pushToHistory(utilization) }
        else { history.gpu.removeAll(keepingCapacity: true) }
        return Snapshot(cpu: c, memory: m, gpu: g, disk: disk, network: network, history: history)
    }
}
