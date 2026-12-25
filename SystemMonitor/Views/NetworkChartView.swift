import SwiftUI

struct NetworkChartView: View {
    let sample: NetworkSample
    @Environment(\.panelInk) private var ink

    private var scale: Double {
        niceByteCeiling(max(sample.downloadHistory.max() ?? 0, sample.uploadHistory.max() ?? 0))
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Network")
                Spacer()
                if let down = sample.downloadBps, let up = sample.uploadBps {
                    rate(down, direction: "down")
                    rate(up, direction: "up").padding(.leading, 11)
                } else {
                    Text("Data unavailable").foregroundStyle(ink.secondary)
                }
            }
            .frame(height: 36)
            GeometryReader { geo in
                let mid = geo.size.height / 2
                let width = geo.size.width - 4
                ZStack {
                    Rectangle().fill(ink.text.opacity(0.2)).frame(height: 0.5)
                    ChartTrace(points: tracePoints(sample.downloadHistory, width: width) {
                        mid - min(1, $0 / scale) * (mid - 2)
                    }, baseline: mid, ink: ink.accent)
                    ChartTrace(points: tracePoints(sample.uploadHistory, width: width) {
                        mid + min(1, $0 / scale) * (mid - 2)
                    }, baseline: mid, ink: ink.secondary, inverted: true)
                }
                .padding(.horizontal, 2)
            }
            .frame(height: 55)
            .help("Last 2 minutes · Download above zero, upload below")
            HStack {
                Text("2 min ago")
                Spacer()
                Text("±" + formatByteRate(scale))
                Spacer()
                Text("Now")
            }
            .font(.system(size: 11))
            .foregroundStyle(ink.secondary)
        }
        .monospacedDigit()
    }

    private func rate(_ n: Double, direction: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "arrow.\(direction)")
                .font(.system(size: 12, weight: .medium)).foregroundStyle(ink.secondary)
            Text(formatByteRate(n))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(direction == "down" ? "Download" : "Upload")
        .accessibilityValue(formatByteRate(n))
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
