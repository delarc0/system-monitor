import SwiftUI

struct PanelView: View {
    @EnvironmentObject private var metrics: MetricsService
    @ObservedObject private var updater = UpdaterController.shared
    @Environment(\.openSettings) private var openSettings
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    private var opaque: Bool { reduceTransparency || contrast == .increased }
    private var ink: PlotInk { PlotInk(scheme: scheme) }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            if let s = metrics.snapshot {
                overview(s)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 10)
                    .background { OverviewSurface(opaque: opaque) }
                    .padding(.horizontal, -11)
                HStack(spacing: 14) {
                    if s.disk.totalGB > 0 {
                        disk(s.disk)
                        Divider().frame(height: 63).opacity(0.45)
                    }
                    NetworkChartView(sample: s.network)
                }
                if metrics.claudeInstalled || metrics.codex != nil {
                    Divider().opacity(0.5)
                    HStack(alignment: .top, spacing: 14) {
                        if metrics.claudeInstalled {
                            allowance("Claude Code", usage: metrics.claude, color: ink.reverse)
                        }
                        if let codex = metrics.codex {
                            if metrics.claudeInstalled { Divider().frame(height: 60).opacity(0.45) }
                            allowance("Codex", usage: codex, color: ink.memory)
                                .help("Last weekly limit reported by a local Codex session")
                        }
                    }
                }
                Divider().opacity(0.5)
                ProcessListView(topCPU: metrics.processes.cpu, topMemory: metrics.processes.memory)
            } else {
                HStack {
                    ProgressView().controlSize(.small)
                    Text("Starting…").foregroundStyle(ink.secondary)
                }
                .frame(maxWidth: .infinity)
            }
            footer
                .padding(.horizontal, -9)
        }
        .font(.system(size: 13))
        .padding(.horizontal, 18)
        .padding(.top, 7)
        .padding(.bottom, 9)
        .frame(width: 380)
        // Keep small, coloured readings legible even over a white or black window.
        .background {
            if opaque {
                Color(nsColor: .windowBackgroundColor)
            } else {
                scheme == .dark ? Color.black.opacity(0.39) : Color.white.opacity(0.60)
            }
        }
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

    private func allowance(_ name: String, usage: WeeklyUsage?, color: Color) -> some View {
        let compact = metrics.claudeInstalled && metrics.codex != nil
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 4) {
                Text(name).fontWeight(.semibold)
                if !compact { Text("This week").font(.system(size: 12)).foregroundStyle(ink.secondary) }
                Spacer(minLength: 0)
                if let usage {
                    Text(String(format: "%.0f%% used", usage.percent)).fontWeight(.medium)
                } else {
                    Text("No data").foregroundStyle(ink.secondary)
                }
            }
            if let usage {
                let elapsed = usage.weekElapsed(at: Date())
                LevelMeter(percent: usage.percent, color: color, marker: elapsed)
                let layout = compact ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout())
                layout {
                    if let elapsed { Text(String(format: "%.0f%% of week elapsed", elapsed * 100)) }
                    if !compact { Spacer(minLength: 4) }
                    if let resets = usage.resets { Text("Resets \(resets)") }
                }
                .foregroundStyle(ink.secondary)
                .font(.system(size: 11))
                let hours = Int(Date().timeIntervalSince(usage.readAt) / 3600)
                if hours > 0 { Text("Last updated \(hours)h ago").font(.caption).foregroundStyle(ink.secondary) }
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.88)
        .monospacedDigit()
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var footer: some View {
        HStack(spacing: 0) {
            Button {
                openSettings()
                NSApp.activate(ignoringOtherApps: true)
            } label: { Label("Settings", systemImage: "gearshape") }
            .keyboardShortcut(",")
            .frame(width: 105)
            Divider().frame(height: 13)
            Button(updater.updateAvailable ? "Update Available…" : "Check for Updates…") {
                updater.checkForUpdates()
            }
            .foregroundStyle(updater.updateAvailable ? ink.line : ink.secondary)
            Divider().frame(height: 13)
            Button("Quit") { NSApp.terminate(nil) }.keyboardShortcut("q")
                .frame(width: 68)
        }
        .buttonStyle(PanelActionStyle())
        .foregroundStyle(.primary)
        .font(.system(size: 12, weight: .medium))
        .padding(3)
        .modifier(PanelActionBar(opaque: opaque))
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
