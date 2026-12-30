import SwiftUI
import AppKit

enum ProcessRanking: String, CaseIterable {
    case cpu = "CPU"
    case memory = "Memory"
}

struct ProcessListView: View {
    let processes: TopProcesses?
    @Binding var ranking: ProcessRanking
    @Environment(\.panelInk) private var ink

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Button(action: ProcessActions.openActivityMonitor) {
                    HStack(spacing: 5) {
                        Text("My processes")
                        Image(systemName: "arrow.up.right").font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(ink.secondary)
                    .frame(height: 27)
                }
                .buttonStyle(RowButtonStyle())
                .help(processHelp)
                .accessibilityValue(processes?.cpuBreakdown ?? "")
                .accessibilityHint("Opens Activity Monitor")
                Spacer()
                Menu {
                    Picker("Rank by", selection: $ranking) {
                        ForEach(ProcessRanking.allCases, id: \.self) { option in
                            Text(option.rawValue).tag(option)
                        }
                    }
                    .pickerStyle(.inline)
                } label: {
                    HStack(spacing: 4) {
                        Text(ranking.rawValue)
                        Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold))
                    }
                    .foregroundStyle(ink.accent)
                    .frame(height: 27)
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("Rank processes by \(ranking.rawValue)")
            }
            .frame(height: 31)

            let items = (ranking == .cpu ? processes?.cpu : processes?.memory) ?? []
            if items.isEmpty {
                Text(processes == nil ? "Measuring…" : "No data")
                    .foregroundStyle(ink.secondary)
                    .frame(maxWidth: .infinity)
                    .frame(height: CGFloat(TopProcesses.visibleCount) * 31)
            } else {
                ForEach(items) { entry in
                    Button(action: ProcessActions.openActivityMonitor) {
                        row(for: entry)
                    }
                    .buttonStyle(RowButtonStyle())
                    .contextMenu {
                        Button("Open Activity Monitor", action: ProcessActions.openActivityMonitor)
                        if let bundlePath = entry.bundlePath {
                            Button("Reveal in Finder") { ProcessActions.reveal(bundlePath) }
                        }
                    }
                }
            }
        }
        .font(.system(size: 13, weight: .medium))
        .padding(.top, 9)
        .padding(.bottom, 12)
    }

    private func row(for entry: ProcessEntry) -> some View {
        let cpu = entry.cpuText
        let memory = memoryText(entry.memoryGB)
        return HStack(spacing: 8) {
            icon(for: entry).frame(width: 20, height: 20)
            Text(entry.name).truncationMode(.tail).layoutPriority(-1)
            Spacer(minLength: 0)
            Text(ranking == .cpu ? cpu : memory).monospacedDigit()
        }
        .frame(height: 31)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(entry.name + (entry.instances > 1 ? ", \(entry.instances) processes" : ""))
        .accessibilityValue("CPU \(cpu), memory \(memory)")
        .accessibilityHint("Opens Activity Monitor")
        .help(tooltip(for: entry))
    }

    @ViewBuilder
    private func icon(for entry: ProcessEntry) -> some View {
        if let bundlePath = entry.bundlePath, ProcessSampler.canReadMetadata(bundlePath) {
            Image(nsImage: AppIconCache.icon(for: bundlePath))
                .resizable()
                .interpolation(.high)
        } else {
            Image(systemName: entry.bundlePath == nil ? "gearshape" : "app")
                .font(.system(size: 14))
                .foregroundStyle(ink.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func memoryText(_ gb: Double) -> String {
        if gb >= 1 { return String(format: "%.2f GB", gb) }
        if gb > 0 && gb * 1024 < 1 { return "<1 MB" }
        return String(format: "%.0f MB", gb * 1024)
    }

    private var processHelp: String {
        let hint = "Your account only. Open Activity Monitor to see system services."
        guard let breakdown = processes?.cpuBreakdown else { return hint }
        return "\(breakdown)\n\n\(hint)"
    }

    private func tooltip(for entry: ProcessEntry) -> String {
        let path = entry.instances > 1
            ? "\(entry.instances) processes · \(entry.executablePath)"
            : entry.executablePath
        let details = path + "\nClick to open Activity Monitor"
        guard ranking == .cpu, let breakdown = processes?.cpuBreakdown else { return details }
        return "\(breakdown)\n\n\(details)"
    }
}

enum ProcessActions {
    /// Activity Monitor can't be told to select a specific process from the
    /// outside, so this opens it and leaves the user one step away.
    @MainActor
    static func openActivityMonitor() {
        let url = URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app")
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    @MainActor
    static func reveal(_ path: String) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }
}

/// `NSWorkspace.icon(forFile:)` hits the filesystem, and these rows redraw on
/// every tick, so resolved icons are kept for the life of the process.
@MainActor
private enum AppIconCache {
    private static var cache: [String: NSImage] = [:]

    static func icon(for bundlePath: String) -> NSImage {
        if let hit = cache[bundlePath] { return hit }
        let image = NSWorkspace.shared.icon(forFile: bundlePath)
        if cache.count >= 128 { cache.removeAll() }
        cache[bundlePath] = image
        return image
    }
}
