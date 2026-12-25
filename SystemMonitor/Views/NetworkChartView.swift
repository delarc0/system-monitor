import SwiftUI

struct NetworkChartView: View {
    let sample: NetworkSample
    @Environment(\.colorScheme) private var scheme

    private var scale: Double {
        niceByteCeiling(max(sample.downloadHistory.max() ?? 0, sample.uploadHistory.max() ?? 0))
    }

    var body: some View {
        let ink = PlotInk(scheme: scheme)
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("Network").fontWeight(.semibold)
                Spacer(minLength: 0)
                Text("±\(formatByteRate(scale))")
                    .font(.system(size: 11)).foregroundStyle(ink.secondary)
            }
            GeometryReader { geo in
                let mid = geo.size.height / 2
                let width = geo.size.width - 4
                ZStack {
                    Rectangle().fill(Color.primary.opacity(0.2)).frame(height: 0.5)
                    ChartTrace(points: tracePoints(sample.downloadHistory, width: width) {
                        mid - min(1, $0 / scale) * (mid - 2)
                    }, baseline: mid, ink: ink.line)
                    .padding(.leading, 2)
                    ChartTrace(points: tracePoints(sample.uploadHistory, width: width) {
                        mid + min(1, $0 / scale) * (mid - 2)
                    }, baseline: mid, ink: ink.reverse, inverted: true)
                    .padding(.leading, 2)
                }
            }
            .frame(height: 33)
            .help("Last 2 minutes · Download above zero, upload below")
            if let down = sample.downloadBps, let up = sample.uploadBps {
                HStack(spacing: 4) {
                    rate(down, direction: "down", ink: ink.line)
                    Spacer(minLength: 0)
                    rate(up, direction: "up", ink: ink.reverse)
                }
            } else {
                Text("Data unavailable").font(.system(size: 11)).foregroundStyle(ink.secondary)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.88)
        .monospacedDigit()
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func rate(_ n: Double, direction: String, ink: Color) -> some View {
        HStack(spacing: 3) {
            Image(systemName: "arrow.\(direction)").fontWeight(.semibold)
            Text(formatByteRate(n)).monospacedDigit()
        }
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(ink)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(direction == "down" ? "Download" : "Upload")
        .accessibilityValue(formatByteRate(n))
    }
}
