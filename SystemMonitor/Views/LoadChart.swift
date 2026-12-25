import SwiftUI

struct PlotInk {
    let scheme: ColorScheme
    private var dark: Bool { scheme == .dark }
    var line: Color { dark ? Color(red: 0.38, green: 0.81, blue: 1) : Color(red: 0.00, green: 0.24, blue: 0.63) }
    var gpu: Color { dark ? Color(red: 0.79, green: 0.69, blue: 1) : Color(red: 0.36, green: 0.17, blue: 0.69) }
    var memory: Color { dark ? Color(red: 0.27, green: 0.85, blue: 0.68) : Color(red: 0.00, green: 0.34, blue: 0.26) }
    var reverse: Color { dark ? Color(red: 1, green: 0.72, blue: 0.46) : Color(red: 0.54, green: 0.18, blue: 0.01) }
    var warning: Color { dark ? Color(red: 1, green: 0.62, blue: 0.6) : Color(red: 0.63, green: 0.08, blue: 0.09) }
    var secondary: Color { Color.primary.opacity(dark ? 0.81 : 0.76) }
}

/// All series end at the same tick. The cursor snaps to actual samples,
/// including during startup when most of the time axis is still empty.
struct LoadChart: View {
    let sample: Snapshot
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateTraces
    @State private var cursor: Int?

    // A sleep or monitoring gap resets the history while the pointer may still be inside.
    private var selection: Int? {
        cursor.flatMap { sample.history.cpu.indices.contains($0) ? $0 : nil }
    }

    private var ink: PlotInk { PlotInk(scheme: scheme) }

    var body: some View {
        let history = sample.history
        VStack(spacing: 8) {
            HStack(spacing: 16) {
                reading("CPU", sample.cpu.overall, ink.line)
                if let gpu = sample.gpu.utilization { reading("GPU", gpu, ink.gpu, dotted: differentiateTraces) }
                if let m = sample.memory { reading("Memory", m.percent, ink.memory, dashed: true) }
            }
            HStack(spacing: 5) {
                VStack(alignment: .trailing, spacing: 0) {
                    Text("100%")
                    Spacer()
                    Text("50%")
                    Spacer()
                    Text("0%")
                }
                .font(.system(size: 10, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(ink.secondary)
                .accessibilityHidden(true)
                GeometryReader { area in
                    let h = max(0, area.size.height - 6)
                    let width = max(0, area.size.width - 6)
                    let step = width / CGFloat(MetricHistory.capacity - 1)
                    ZStack(alignment: .topLeading) {
                        grid(width: width, height: h)
                        if let cursor = selection {
                            Rectangle().fill(ink.secondary).frame(width: 1, height: h)
                                .offset(x: width - step * CGFloat(cursor) - 0.5)
                        }
                        series(history.cpu, width, h, ink.line, shaded: true)
                        if sample.gpu.utilization != nil {
                            series(history.gpu, width, h, ink.gpu, dash: differentiateTraces ? [1, 4] : [])
                        }
                        if sample.memory != nil { series(history.memory, width, h, ink.memory, dash: [4, 3]) }
                    }
                    .padding(3)
                    .contentShape(Rectangle())
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let point):
                            cursor = history.offset(at: point.x - 3, width: width)
                        case .ended: cursor = nil
                        }
                    }
                }
            }
            .frame(height: 74)
            .accessibilityHidden(true)
            HStack(spacing: 8) {
                if let cursor = selection {
                    Text(cursor == 0 ? "Now" : "\(Int(Double(cursor) * MetricsService.interval))s ago")
                    Spacer()
                    valueAtCursor("CPU", history.cpu, cursor, ink.line)
                    if sample.gpu.utilization != nil { valueAtCursor("GPU", history.gpu, cursor, ink.gpu) }
                    if sample.memory != nil { valueAtCursor("Memory", history.memory, cursor, ink.memory) }
                } else {
                    HStack {
                        Text("2 min ago")
                        Spacer()
                        Text("Now")
                    }
                    .overlay { Text("1 min ago") }
                    .padding(.leading, 35)
                }
            }
            .font(.system(size: 11))
            .monospacedDigit()
            .foregroundStyle(ink.secondary)
        }
    }

    private func reading(_ label: String, _ value: Double, _ tint: Color, dashed: Bool = false, dotted: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                if dotted {
                    HStack(spacing: 2.5) {
                        ForEach(0..<3) { _ in Circle().fill(tint).frame(width: 3, height: 3) }
                    }
                } else if dashed {
                    HStack(spacing: 2) {
                        Capsule().fill(tint).frame(width: 6, height: 3)
                        Capsule().fill(tint).frame(width: 6, height: 3)
                    }
                } else {
                    Capsule().fill(tint).frame(width: 14, height: 3)
                }
                Text(label).font(.system(size: 12, weight: .medium))
            }
            HStack(alignment: .firstTextBaseline, spacing: 1) {
                Text(String(format: "%.0f", value)).font(.system(size: 28, weight: .semibold)).monospacedDigit()
                Text("%").font(.system(size: 15, weight: .medium)).foregroundStyle(ink.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(String(format: "%.0f%%", value))
    }

    @ViewBuilder
    private func valueAtCursor(_ label: String, _ values: [Double], _ index: Int, _ tint: Color) -> some View {
        if values.indices.contains(index) {
            Text(label + String(format: " %.0f%%", values[values.count - index - 1]))
                .foregroundStyle(tint)
        }
    }

    private func grid(width: CGFloat, height: CGFloat) -> some View {
        Path { path in
            for i in 0...4 {
                let fraction = CGFloat(i) / 4
                path.move(to: CGPoint(x: 0, y: fraction * height))
                path.addLine(to: CGPoint(x: width, y: fraction * height))
                path.move(to: CGPoint(x: fraction * width, y: 0))
                path.addLine(to: CGPoint(x: fraction * width, y: height))
            }
        }
        .stroke(Color.primary.opacity(0.13), style: StrokeStyle(lineWidth: 0.65, dash: [2, 3]))
    }

    @ViewBuilder
    private func series(_ values: [Double], _ width: CGFloat, _ height: CGFloat,
                        _ color: Color, shaded: Bool = false, dash: [CGFloat] = []) -> some View {
        let points = tracePoints(values, width: width) { height * (1 - min(1, max(0, $0 / 100))) }
        if let latest = points.last {
            if shaded, points.count > 1 {
                traceArea(points, baseline: height).fill(
                    LinearGradient(colors: [color.opacity(0.28), color.opacity(0.015)], startPoint: .top, endPoint: .bottom)
                )
            }
            traceLine(points).stroke(color, style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round, dash: dash))
            let spot = selection.flatMap { points.indices.contains($0) ? points[points.count - $0 - 1] : nil }
            if let spot {
                Circle().fill(Color(nsColor: .windowBackgroundColor))
                    .stroke(color, lineWidth: 2)
                    .frame(width: 6, height: 6)
                    .position(spot)
            } else if selection == nil {
                Circle().fill(color)
                    .frame(width: 5, height: 5)
                    .background { Circle().fill(color.opacity(0.19)).padding(-2.5) }
                    .position(latest)
            }
        }
    }
}

struct ChartTrace: View {
    let points: [CGPoint]
    let baseline: CGFloat
    let ink: Color
    var inverted = false

    var body: some View {
        if let last = points.last {
            ZStack(alignment: .topLeading) {
                traceArea(points, baseline: baseline).fill(
                    LinearGradient(colors: [ink.opacity(0.3), ink.opacity(0.035)],
                                   startPoint: inverted ? .bottom : .top,
                                   endPoint: inverted ? .top : .bottom)
                )
                traceLine(points).stroke(ink, style: StrokeStyle(lineWidth: 1.45, lineCap: .round, lineJoin: .round))
                Circle().fill(ink).frame(width: 4, height: 4).position(last)
            }
        }
    }
}

struct LevelMeter: View {
    let percent: Double
    let color: Color
    var marker: Double? = nil

    var body: some View {
        GeometryReader { area in
            let width = area.size.width
            let fraction = max(0, min(percent / 100, 1))
            Capsule().fill(Color.primary.opacity(0.11))
                .overlay(alignment: .leading) {
                    Capsule()
                        .fill(color.gradient)
                        .frame(width: width * fraction)
                }
                .overlay(alignment: .leading) {
                    if let marker {
                        RoundedRectangle(cornerRadius: 1)
                            .fill(.primary)
                            .frame(width: 2, height: area.size.height + 6)
                            .offset(x: (width - 2) * min(max(marker, 0), 1))
                    }
                }
        }
        .frame(height: 6)
        .accessibilityHidden(true)
    }
}

/// x is scaled against the history's capacity, not `values.count`, so a partial
/// series fills in from the right instead of stretching a few samples across the width.
func tracePoints(_ values: [Double], width: CGFloat, y: (Double) -> CGFloat) -> [CGPoint] {
    let slots = max(MetricHistory.capacity, values.count)
    let step = width / CGFloat(slots - 1)
    let leading = slots - values.count      // empty slots, kept on the left
    return values.enumerated().map { index, value in
        CGPoint(x: CGFloat(leading + index) * step, y: y(value))
    }
}

func traceLine(_ points: [CGPoint]) -> Path {
    var path = Path()
    path.addLines(points)
    return path
}

/// Built with explicit `addLine` calls: `addLines` begins with its own `move(to:)`,
/// which orphans the baseline corner and leaves the shape closing diagonally back to
/// the first sample, so a flat series renders as a wedge rising left to right.
func traceArea(_ points: [CGPoint], baseline: CGFloat) -> Path {
    var path = Path()
    path.move(to: CGPoint(x: points[0].x, y: baseline))
    for point in points {
        path.addLine(to: point)
    }
    path.addLine(to: CGPoint(x: points[points.count - 1].x, y: baseline))
    path.closeSubpath()
    return path
}
