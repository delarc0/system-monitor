import SwiftUI

/// The popover provides the desktop blur. Keep the plot on one quieter surface.
struct OverviewSurface: View {
    @Environment(\.colorScheme) private var scheme
    let opaque: Bool

    var body: some View {
        let dark = scheme == .dark
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        let ink = PlotInk(scheme: scheme)
        if opaque {
            shape.fill(Color(nsColor: .controlBackgroundColor))
                .overlay { shape.strokeBorder(Color.primary.opacity(0.32), lineWidth: 1) }
        } else {
            shape.fill(dark ? Color.white.opacity(0.035) : Color.white.opacity(0.33))
                .overlay {
                    LinearGradient(colors: [ink.line, ink.gpu, ink.memory], startPoint: .leading, endPoint: .trailing)
                        .opacity(dark ? 0.19 : 0.10)
                        .mask(LinearGradient(colors: [.white, .clear], startPoint: .top, endPoint: .center))
                        .clipShape(shape)
                }
                .overlay {
                    shape.strokeBorder(
                        LinearGradient(colors: [.white.opacity(dark ? 0.42 : 1), .white.opacity(0.07),
                                                .white.opacity(dark ? 0.23 : 0.80)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing),
                        lineWidth: 0.75
                    )
                }
        }
    }
}

struct PanelActionBar: ViewModifier {
    let opaque: Bool

    func body(content: Content) -> some View {
        if opaque {
            content.background(Color(nsColor: .controlBackgroundColor), in: Capsule())
                .overlay { Capsule().strokeBorder(Color.primary.opacity(0.32), lineWidth: 1) }
        } else if #available(macOS 26, *) {
            content.glassEffect(.regular, in: Capsule())
        } else {
            content.background(.regularMaterial, in: Capsule())
        }
    }
}

struct PanelActionStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(maxWidth: .infinity, minHeight: 27)
            .contentShape(Capsule())
            .background {
                Capsule().fill(Color.primary.opacity(configuration.isPressed ? 0.16 : (hovering ? 0.08 : 0)))
            }
            .onHover { hovering = $0 }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovering)
    }
}
