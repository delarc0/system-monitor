import Foundation

enum MenuBarDisplay: String, CaseIterable, Identifiable {
    case cpu = "cpu"
    case cpuMem = "cpu+mem"
    case cpuGpu = "cpu+gpu"
    case all = "all"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .cpu: return "CPU"
        case .cpuMem: return "CPU + Memory"
        case .cpuGpu: return "CPU + GPU"
        case .all: return "CPU + GPU + Memory"
        }
    }
}

/// @Published + didSet so changes reliably fire objectWillChange; @AppStorage inside
/// an ObservableObject doesn't.
@MainActor
final class AppPreferences: ObservableObject {
    static let shared = AppPreferences()

    private let defaults: UserDefaults
    private static let cliKey = "allowClaudeCLI"
    private static let displayKey = "menuBarDisplay"

    @Published var menuBarDisplay: MenuBarDisplay {
        didSet { defaults.set(menuBarDisplay.rawValue, forKey: Self.displayKey) }
    }

    @Published var allowClaudeCLI: Bool {
        didSet { defaults.set(allowClaudeCLI, forKey: Self.cliKey) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        allowClaudeCLI = defaults.bool(forKey: Self.cliKey)
        let stored = defaults.string(forKey: Self.displayKey) ?? ""
        menuBarDisplay = MenuBarDisplay(rawValue: stored) ?? .cpuMem
    }
}
