import SwiftUI

struct WeeklyMeters: View {
    let claude: WeeklyUsage?
    let codex: WeeklyUsage?
    let expanded: Bool
    @Environment(\.panelInk) private var ink

    var body: some View {
        let now = Date()
        Group {
            if let claude, let codex, !expanded {
                HStack(spacing: 25) {
                    compact("Claude", claude, now)
                    compact("Codex", codex, now)
                }
                .padding(.vertical, 15)
            } else {
                VStack(spacing: 0) {
                    if let claude { row("Claude Code", claude, now) }
                    if let codex { row("Codex", codex, now) }
                }
                .padding(.vertical, 9)
            }
        }
        .font(.system(size: 13, weight: .medium))
        .accessibilityElement(children: .combine)
    }

    private func compact(_ name: String, _ usage: WeeklyUsage, _ now: Date) -> some View {
        VStack(spacing: 6) {
            HStack {
                Text(name)
                Spacer()
                reading(usage, now)
            }
            meter(usage, now)
        }
    }

    private func row(_ name: String, _ usage: WeeklyUsage, _ now: Date) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                Text(name).frame(width: 107, alignment: .leading)
                meter(usage, now)
                reading(usage, now).frame(width: 60, alignment: .trailing)
            }
            .frame(height: 31)
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(ink.text)
            if expanded {
                HStack {
                    if let resets = usage.resets { Text("Resets \(resets)") }
                    Spacer(minLength: 4)
                    if let elapsed = usage.weekElapsed(at: now) {
                        Text(String(format: "%.0f%% of week elapsed", elapsed * 100))
                    }
                }
                .padding(.bottom, 8)
                let age = Int(now.timeIntervalSince(usage.readAt) / 3600)
                if age > 0 || usage.resets == nil {
                    Text(age > 0 ? "Updated \(age)h ago" : "Updated within the last hour").padding(.bottom, 6)
                }
            }
        }
        .font(.system(size: 12))
        .foregroundStyle(ink.secondary)
    }

    private func reading(_ usage: WeeklyUsage, _ now: Date) -> some View {
        Text(String(format: "%.0f%%", usage.percent))
            .monospacedDigit()
            .foregroundStyle(now.timeIntervalSince(usage.readAt) >= 3600 ? ink.secondary : ink.text)
            .accessibilityLabel(String(format: "%.0f%% used this week", usage.percent))
    }

    private func meter(_ usage: WeeklyUsage, _ now: Date) -> some View {
        GeometryReader { geo in
            let width = geo.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(ink.text.opacity(0.13)).frame(height: 4)
                Capsule().fill(ink.text.opacity(0.91)).frame(width: width * usage.percent / 100, height: 4)
                if let elapsed = usage.weekElapsed(at: now) {
                    Rectangle().fill(ink.text).frame(width: 1.5, height: 10)
                        .padding(.horizontal, 1.25)
                        .background(ink.surface)
                        .offset(x: (width - 4) * elapsed)
                }
            }
            .frame(height: 12)
        }
        .frame(height: 12)
        .accessibilityHidden(true)
    }
}
