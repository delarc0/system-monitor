import SwiftUI

/// The rows share a time axis. Each metric can have a different first valid sample.
struct LoadChart: View {
    let sample: Snapshot
    let cpuBreakdown: String?
    let rank: (ProcessRanking) -> Void
    @Environment(\.panelInk) private var ink
    @State private var cursor: Int?

    private static let labelWidth: CGFloat = 69
    private static let graphWidth: CGFloat = 210
    private static let slot = graphWidth / CGFloat(MetricHistory.capacity)

    private var selection: Int? {
        cursor.flatMap { sample.history.cpu.indices.contains($0) ? $0 : nil }
    }

    var body: some View {
        let history = sample.history
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                Button { rank(.cpu) } label: {
                    row("CPU", values: history.cpu)
                }
                .help(cpuHelp)
                if sample.gpu.utilization != nil {
                    row("GPU", values: history.gpu)
                }
                if let memory = sample.memory {
                    Button { rank(.memory) } label: {
                        row("Memory", values: history.memory)
                    }
                    .help(String(format: "%.1f of %.0f GB used · %.1f GB swap\nRank processes by memory",
                                 memory.usedGB, memory.totalGB, memory.swapUsedGB))
                }
            }
            .buttonStyle(.plain)
            .contentShape(Rectangle())
            .overlay(alignment: .leading) {
                if let selection {
                    let x = Self.labelWidth + Self.graphWidth - (CGFloat(selection) + 0.5) * Self.slot
                    Capsule().fill(ink.text).frame(width: 1.5)
                        .background { Capsule().fill(ink.surface).padding(-0.75) }
                        .padding(.vertical, 4)
                        .offset(x: x - 0.75)
                        .allowsHitTesting(false)
                }
            }
            .onContinuousHover { phase in
                switch phase {
                case .active(let point):
                    let x = point.x - Self.labelWidth
                    cursor = history.offset(at: x, width: Self.graphWidth)
                case .ended: cursor = nil
                }
            }
            .padding(.top, 11)

            HStack {
                Text("2 min ago")
                Spacer()
                Text("Now")
            }
            .overlay {
                if let selection, selection > 0 {
                    Text("\(Int(Double(selection) * MetricsService.interval))s ago")
                        .foregroundStyle(ink.text).monospacedDigit()
                }
            }
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(ink.secondary)
            .frame(width: Self.graphWidth, height: 15)
            .padding(.leading, Self.labelWidth)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, 13)
        }
    }

    private var cpuHelp: String {
        let hint = "Click to rank processes by CPU usage"
        guard selection == nil, let cpuBreakdown else { return hint }
        return "\(cpuBreakdown)\n\n\(hint)"
    }

    private func row(_ label: String, values: [Double]) -> some View {
        let number = values.reading(ticksAgo: selection ?? 0)
        let reading = number.map { String(format: "%.0f%%", $0) } ?? "–"
        return HStack(spacing: 0) {
            Text(label).tracking(-0.2)
                .frame(width: Self.labelWidth, alignment: .leading)
            HistoryBars(values: values)
                .frame(width: Self.graphWidth, height: 33)
            Text(reading)
                .font(.system(size: 16, weight: .semibold)).tracking(-0.35).monospacedDigit()
                .foregroundStyle(selection == nil ? ink.text : ink.accent)
                .frame(width: 57, alignment: .trailing)
        }
        .frame(height: 49)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(number == nil ? "No reading" : reading)
    }
}

private struct HistoryBars: View {
    let values: [Double]
    @Environment(\.panelInk) private var ink
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        Canvas { context, size in
            let count = MetricHistory.capacity
            let step = size.width / CGFloat(count)
            for i in 0..<count {
                let x = (CGFloat(i) + 0.5) * step
                guard let value = values.reading(ticksAgo: count - i - 1) else {
                    let dot = CGRect(x: x - 0.5, y: size.height - 1, width: 1, height: 1)
                    context.fill(Path(dot), with: .color(ink.secondary.opacity(0.4)))
                    continue
                }
                let height = max(0.75, size.height * min(value, 100) / 100)
                let bar = CGRect(x: x - 1, y: size.height - height, width: 2, height: height)
                let opacity = contrast == .increased ? 1 : 0.74 + 0.26 * Double(i) / Double(count - 1)
                context.fill(Path(roundedRect: bar, cornerRadius: 1), with: .color(ink.accent.opacity(opacity)))
            }
        }
        .accessibilityHidden(true)
    }
}
