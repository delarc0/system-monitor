import SwiftUI
import AppKit

struct ProcessListView: View {
    private enum Column: String {
        case cpu = "Top CPU"
        case memory = "Top Memory"
    }

    @State private var sortBy: Column = .cpu
    let processes: TopProcesses?

    @Environment(\.colorScheme) private var scheme
    private var ink: PlotInk { PlotInk(scheme: scheme) }

    private func sort(_ column: Column, width: CGFloat) -> some View {
        let active = sortBy == column
        return Button {
            sortBy = column
        } label: {
            HStack(spacing: 3) {
                if active {
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
                }
                Text(column == .cpu ? "CPU" : "Memory")
            }
            .font(.system(size: 12, weight: active ? .semibold : .medium))
            .foregroundStyle(active ? ink.line : ink.secondary)
            .padding(.horizontal, 7)
            .frame(height: 23)
            .background {
                if active {
                    Capsule().fill(ink.line.opacity(0.12))
                        .overlay { Capsule().strokeBorder(ink.line.opacity(0.22), lineWidth: 0.5) }
                }
            }
            .padding(.trailing, -7)
            .frame(width: width, alignment: .trailing)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(column == .cpu ? "Sort by CPU · 100% is one logical core" : "Sort by memory")
        .accessibilityLabel(column.rawValue)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 10) {
                Button(action: ProcessActions.openActivityMonitor) {
                    HStack(spacing: 4) {
                        Text("My processes").fontWeight(.semibold)
                        Image(systemName: "arrow.up.right").font(.caption2).foregroundStyle(ink.secondary)
                    }
                }
                .buttonStyle(.plain)
                .help("Your account only. Open Activity Monitor to see system services.")
                .accessibilityHint("Opens Activity Monitor")
                Spacer()
                sort(.cpu, width: 65)
                sort(.memory, width: 74)
            }
            .padding(.bottom, 2)

            let items = (sortBy == .cpu ? processes?.cpu : processes?.memory) ?? []
            if items.isEmpty {
                // Reserve five 22-point rows and their gaps during the initial CPU sample.
                Text(processes == nil ? "Measuring…" : "No data")
                    .font(.caption)
                    .foregroundStyle(ink.secondary)
                    .frame(maxWidth: .infinity)
                    .frame(height: 5 * 22 + 4 * 3)
            } else {
                ForEach(items) { entry in
                    Button {
                        ProcessActions.openActivityMonitor()
                    } label: {
                        row(for: entry)
                    }
                    .buttonStyle(RowButtonStyle())
                    .contextMenu {
                        Button("Open Activity Monitor") {
                            ProcessActions.openActivityMonitor()
                        }
                        if let bundlePath = entry.bundlePath {
                            Button("Reveal in Finder") {
                                ProcessActions.reveal(bundlePath)
                            }
                        }
                    }
                }
            }
        }
    }

    private func row(for entry: ProcessEntry) -> some View {
        HStack(spacing: 10) {
            icon(for: entry)
                .frame(width: 18, height: 18)

            Text(entry.name)
                .font(.system(size: 13))
                .lineLimit(1)
                .truncationMode(.tail)
                .layoutPriority(-1)

            // A merged row hides how many processes it represents; say so.
            if entry.instances > 1 {
                Text("×\(entry.instances)")
                    .font(.system(size: 11))
                    .monospacedDigit()
                    .foregroundStyle(ink.secondary)
            }

            Spacer(minLength: 8)

            Text(String(format: "%.1f%%", entry.cpu))
                .frame(width: 65, alignment: .trailing)
                .foregroundStyle(sortBy == .cpu ? Color.primary : ink.secondary)
            Text(memoryText(entry.memoryGB))
                .frame(width: 74, alignment: .trailing)
                .foregroundStyle(sortBy == .memory ? Color.primary : ink.secondary)
        }
        .font(.system(size: 12))
        .monospacedDigit()
        .lineLimit(1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(entry.name + (entry.instances > 1 ? ", \(entry.instances) processes" : ""))
        .accessibilityValue(String(format: "CPU %.1f%%, memory %@", entry.cpu, memoryText(entry.memoryGB)))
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
                .font(.system(size: 11))
                .foregroundStyle(ink.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func memoryText(_ gb: Double) -> String {
        if gb >= 1 { return String(format: "%.2f GB", gb) }
        if gb > 0 && gb * 1024 < 1 { return "<1 MB" }
        return String(format: "%.0f MB", gb * 1024)
    }

    private func tooltip(for entry: ProcessEntry) -> String {
        let path = entry.instances > 1
            ? "\(entry.instances) processes · \(entry.executablePath)"
            : entry.executablePath
        return path + "\n100% CPU equals one logical core. Click to open Activity Monitor"
    }
}

/// A borderless row that highlights on hover, so it reads as clickable without
/// putting a button chrome on every line.
private struct RowButtonStyle: ButtonStyle {
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.vertical, 2)
            .background(
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color.primary.opacity(hovering ? 0.07 : 0))
            )
            .contentShape(RoundedRectangle(cornerRadius: 4))
            .opacity(configuration.isPressed ? 0.6 : 1)
            .onHover { hovering = $0 }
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
