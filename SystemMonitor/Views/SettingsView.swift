import SwiftUI
import ServiceManagement

struct SettingsView: View {
    @ObservedObject private var prefs = AppPreferences.shared
    @State private var loginStatus = SMAppService.mainApp.status
    @State private var loginError: String?

    private var version: String {
        let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        return "\(short) (\(build))"
    }

    var body: some View {
        Form {
            Picker("Menu bar display", selection: $prefs.menuBarDisplay) {
                ForEach(MenuBarDisplay.allCases) { Text($0.title).tag($0) }
            }

            Toggle("Launch at login", isOn: Binding(
                get: { loginStatus == .enabled },
                set: setLaunchAtLogin
            ))
            if loginStatus == .requiresApproval {
                Button("Allow System Monitor in Login Items…") {
                    SMAppService.openSystemSettingsLoginItems()
                }
            } else if let loginError {
                Text(loginError).font(.caption).foregroundStyle(.secondary)
            }

            Toggle(isOn: $prefs.allowClaudeCLI) {
                Text("Allow Claude Code CLI fallback")
                Text("Run claude -p /usage over the network when local usage is missing or 15 minutes old.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .onChange(of: prefs.allowClaudeCLI) {
                MetricsService.shared.claudePreferenceChanged()
            }

            LabeledContent("Version", value: version)
        }
        .formStyle(.grouped)
        .frame(width: 420)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear { loginStatus = SMAppService.mainApp.status }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            loginStatus = SMAppService.mainApp.status
        }
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        loginError = nil
        do {
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
        } catch {
            loginError = error.localizedDescription
        }
        loginStatus = SMAppService.mainApp.status
        if enabled, loginStatus == .requiresApproval {
            SMAppService.openSystemSettingsLoginItems()
        }
    }
}
