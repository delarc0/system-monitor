import SwiftUI

struct PanelView: View {
    private enum Section { case overview, storage, weekly }

    @EnvironmentObject private var metrics: MetricsService
    @ObservedObject private var updater = UpdaterController.shared
    @Environment(\.openSettings) private var openSettings
    @Environment(\.panelInk) private var ink
    @State private var section: Section = .overview
    @State private var ranking: ProcessRanking = .cpu

    var body: some View {
        VStack(spacing: 0) {
            if let sample = metrics.snapshot {
                LoadChart(sample: sample, cpuBreakdown: metrics.processes?.cpuBreakdown) { order in
                    ranking = order
                    section = .overview
                }
                warnings(sample)
                PanelRule()
                if section == .storage {
                    storage(sample)
                } else {
                    ProcessListView(processes: metrics.processes, ranking: $ranking)
                }
                if metrics.claude != nil || metrics.codex != nil {
                    PanelRule()
                    Button {
                        section = section == .weekly ? .overview : .weekly
                    } label: {
                        WeeklyMeters(claude: metrics.claude, codex: metrics.codex, expanded: section == .weekly)
                    }
                    .buttonStyle(RowButtonStyle())
                    .accessibilityHint(section == .weekly ? "Hide weekly details" : "Show weekly reset dates")
                }
                PanelRule()
            } else {
                HStack {
                    ProgressView().controlSize(.small)
                    Text("Starting…").foregroundStyle(ink.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 65)
            }
            footer
        }
        .onChange(of: metrics.claude == nil && metrics.codex == nil) { _, empty in
            if empty && section == .weekly { section = .overview }
        }
        .font(.system(size: 14, weight: .medium))
        .foregroundStyle(ink.text)
        .lineLimit(1)
        .minimumScaleFactor(0.88)
        .padding(.horizontal, 22)
        .frame(width: 380)
        .background(ink.surface)
    }

    private func storage(_ sample: Snapshot) -> some View {
        let disk = sample.disk
        return VStack(spacing: 0) {
            if disk.totalGB > 0 {
                HStack {
                    Text("Disk")
                    Spacer()
                    Text(String(format: "%.0f of %.0f GB free", disk.freeGB, disk.totalGB))
                        .monospacedDigit()
                }
                .frame(height: 30)
                .foregroundStyle(disk.isLow ? ink.warning : ink.text)
                HStack {
                    Text("Read \(formatByteRate(disk.readBps))")
                    Spacer()
                    Text("Write \(formatByteRate(disk.writeBps))")
                }
                .font(.system(size: 12))
                .monospacedDigit()
                .foregroundStyle(ink.secondary)
                .padding(.bottom, 9)
                PanelRule()
            }
            NetworkChartView(sample: sample.network)
        }
        .padding(.vertical, 12)
    }

    private var footer: some View {
        HStack(spacing: 7) {
            if metrics.snapshot != nil {
                Button {
                    section = section == .overview ? .storage : .overview
                } label: {
                    HStack(spacing: 7) {
                        if section == .overview {
                            Text("Disk & network")
                            Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                        } else {
                            Image(systemName: "arrow.left").font(.system(size: 12, weight: .semibold))
                            Text("Overview")
                        }
                    }
                    .frame(height: 30)
                    .foregroundStyle(ink.secondary)
                }
                .buttonStyle(RowButtonStyle())
            }
            Spacer()
            if updater.updateAvailable {
                Button("Update available…", action: updater.checkForUpdates)
                    .buttonStyle(RowButtonStyle()).foregroundStyle(ink.accent)
            }
            Menu {
                Button("Settings…") {
                    openSettings()
                    NSApp.activate(ignoringOtherApps: true)
                }
                .keyboardShortcut(",")
                Button(updater.updateAvailable ? "Update Available…" : "Check for Updates…", action: updater.checkForUpdates)
                Divider()
                Button("Quit System Monitor") { NSApp.terminate(nil) }.keyboardShortcut("q")
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(ink.text)
                    .frame(width: 28, height: 30)
                    .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("System Monitor menu")
        }
        .font(.system(size: 13, weight: .medium))
        .frame(height: 46)
    }

    @ViewBuilder private func warnings(_ sample: Snapshot) -> some View {
        let thermal = switch sample.cpu.thermal {
        case .fair: "Thermal fair"
        case .serious: "Thermal serious"
        case .critical: "Thermal critical"
        default: ""
        }
        if !thermal.isEmpty {
            warning(thermal, icon: "thermometer.medium")
        }
        if let m = sample.memory, m.pressure != .normal {
            let state = m.pressure == .critical ? "critical" : "high"
            warning(String(format: "Memory pressure \(state) · %.1f GB swap", m.swapUsedGB), icon: "memorychip")
        }
        if sample.disk.isLow && section != .storage {
            warning(String(format: "Low disk space · %.1f GB free", sample.disk.freeGB), icon: "exclamationmark.triangle")
        }
    }

    private func warning(_ text: String, icon: String) -> some View {
        Label(text, systemImage: icon)
            .foregroundStyle(ink.warning)
            .font(.system(size: 12, weight: .medium))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, 9)
    }
}
