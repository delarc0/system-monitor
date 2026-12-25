import SwiftUI

struct PanelView: View {
    @EnvironmentObject private var metrics: MetricsService
    @ObservedObject private var updater = UpdaterController.shared
    @Environment(\.openSettings) private var openSettings
    @Environment(\.colorScheme) private var scheme

    private var ink: PlotInk { PlotInk(scheme: scheme) }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            if let s = metrics.snapshot {
                overview(s)
                Divider()
                HStack(spacing: 14) {
                    if s.disk.totalGB > 0 {
                        disk(s.disk)
                        Divider().frame(height: 63)
                    }
                    NetworkChartView(sample: s.network)
                }
                if metrics.claudeInstalled {
                    Divider()
                    allowance
                }
                Divider()
                ProcessListView(topCPU: metrics.processes.cpu, topMemory: metrics.processes.memory)
            } else {
                HStack {
                    ProgressView().controlSize(.small)
                    Text("Starting…").foregroundStyle(ink.secondary)
                }
                .frame(maxWidth: .infinity)
            }
            Divider()
            footer
        }
        .font(.system(size: 13))
        .padding(.horizontal, 18)
        .padding(.top, 15)
        .padding(.bottom, 11)
        .frame(width: 380)
    }

    private func overview(_ s: Snapshot) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            LoadChart(sample: s)
            if let thermal = thermalSubline(s.cpu.thermal) {
                Label(thermal, systemImage: "thermometer.medium").foregroundStyle(ink.warning)
            }
            if let m = s.memory {
                HStack(spacing: 6) {
                    Image(systemName: "memorychip").frame(width: 17)
                    Text(String(format: "%.1f of %.0f GB", m.usedGB, m.totalGB))
                    Spacer(minLength: 0)
                    if m.pressure != .normal {
                        Text(m.pressure == .critical ? "Pressure critical" : "Pressure high")
                            .foregroundStyle(ink.warning)
                            .minimumScaleFactor(0.8)
                    }
                    if m.swapUsedGB > 0.1 { Text(String(format: "%.1f GB swap", m.swapUsedGB)) }
                }
                .font(.system(size: 12))
                .lineLimit(1)
                .foregroundStyle(ink.secondary)
                .monospacedDigit()
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func disk(_ d: DiskSample) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 5) {
                Text("Disk").fontWeight(.semibold)
                if d.isLow { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(ink.warning) }
                Spacer(minLength: 0)
                Text(String(format: "%.0f%% used", d.percent))
                    .foregroundStyle(d.isLow ? ink.warning : ink.secondary)
            }
            Text(String(format: "%.0f of %.0f GB free", d.freeGB, d.totalGB))
                .foregroundStyle(d.isLow ? ink.warning : Color.primary)
                .font(.system(size: 12))
            LevelMeter(percent: d.percent, color: d.isLow ? ink.warning : ink.secondary)
                .padding(.vertical, 1)
            HStack(spacing: 4) {
                Text("R \(formatByteRate(d.readBps))")
                Spacer(minLength: 0)
                Text("W \(formatByteRate(d.writeBps))")
            }
            .font(.system(size: 11)).foregroundStyle(ink.secondary)
            .help("Read \(formatByteRate(d.readBps)) · Write \(formatByteRate(d.writeBps))")
        }
        .lineLimit(1)
        .minimumScaleFactor(0.9)
        .monospacedDigit()
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var allowance: some View {
        VStack(spacing: 7) {
            HStack {
                Text("Claude Code").fontWeight(.semibold)
                Text("This week").font(.system(size: 12)).foregroundStyle(ink.secondary)
                Spacer()
                if let usage = metrics.claude {
                    Text(String(format: "%.0f%% used", usage.percent)).fontWeight(.medium)
                } else {
                    Text("No data").foregroundStyle(ink.secondary)
                }
            }
            if let usage = metrics.claude {
                let elapsed = usage.weekElapsed(at: Date())
                LevelMeter(percent: usage.percent, color: ink.reverse, marker: elapsed)
                HStack {
                    if let elapsed { Text(String(format: "%.0f%% of week elapsed", elapsed * 100)) }
                    Spacer(minLength: 4)
                    if let resets = usage.resets { Text("Resets \(resets)") }
                }
                .foregroundStyle(ink.secondary)
                .font(.system(size: 11))
                let hours = Int(Date().timeIntervalSince(usage.readAt) / 3600)
                if hours > 0 { Text("Last updated \(hours)h ago").font(.caption).foregroundStyle(ink.secondary) }
            }
        }
        .monospacedDigit()
    }

    private var footer: some View {
        HStack(spacing: 12) {
            Button {
                openSettings()
                NSApp.activate(ignoringOtherApps: true)
            } label: { Label("Settings", systemImage: "gearshape") }
            .keyboardShortcut(",")
            Spacer()
            Button(updater.updateAvailable ? "Update Available…" : "Check for Updates…") {
                updater.checkForUpdates()
            }
            .foregroundStyle(updater.updateAvailable ? ink.line : ink.secondary)
            Spacer()
            Button("Quit") { NSApp.terminate(nil) }.keyboardShortcut("q")
        }
        .buttonStyle(.plain)
        .foregroundStyle(ink.secondary)
        .font(.system(size: 12))
    }

    private func thermalSubline(_ thermal: ProcessInfo.ThermalState) -> String? {
        switch thermal {
        case .fair: return "Thermal fair"
        case .serious: return "Thermal serious"
        case .critical: return "Thermal critical"
        default: return nil
        }
    }
}
