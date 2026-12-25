import SwiftUI

struct PanelInk {
    let dark: Bool
    var surface: Color { Color(rgb: dark ? 0x1C1C1C : 0xF8F7F4) }
    var text: Color { Color(rgb: dark ? 0xF5F6F7 : 0x17191B) }
    var secondary: Color { Color(rgb: dark ? 0xB1B6BE : 0x60656C) }
    var accent: Color { Color(rgb: dark ? 0xFF7449 : 0xC63409) }
    var warning: Color { Color(rgb: dark ? 0xFF9A94 : 0xA11417) }
}

extension EnvironmentValues {
    var panelInk: PanelInk { PanelInk(dark: colorScheme == .dark) }
}

private extension Color {
    init(rgb: Int) {
        self.init(.sRGB, red: Double(rgb >> 16) / 255, green: Double(rgb >> 8 & 255) / 255,
                  blue: Double(rgb & 255) / 255)
    }
}

struct PanelRule: View {
    @Environment(\.panelInk) private var ink
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        Rectangle().fill(ink.text.opacity(contrast == .increased ? 0.45 : 0.16))
            .frame(height: 0.5)
            .accessibilityHidden(true)
    }
}

struct RowButtonStyle: ButtonStyle {
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .background {
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color.primary.opacity(configuration.isPressed ? 0.13 : (hovering ? 0.06 : 0)))
                    .padding(.horizontal, -6)
            }
            .onHover { hovering = $0 }
    }
}
