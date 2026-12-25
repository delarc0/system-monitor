import Foundation
import Sparkle

/// A menu bar app has no Dock icon. A scheduled alert behind other windows
/// needs a way back into focus from the panel.
@MainActor
final class UpdaterController: NSObject, ObservableObject, @MainActor SPUStandardUserDriverDelegate {
    static let shared = UpdaterController()
    @Published private(set) var updateAvailable = false
    private lazy var controller = SPUStandardUpdaterController(
        startingUpdater: true, updaterDelegate: nil, userDriverDelegate: self
    )

    private override init() {
        super.init()
        _ = controller
    }

    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverWillHandleShowingUpdate(
        _ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState
    ) {
        updateAvailable = !state.userInitiated
    }

    func standardUserDriverWillFinishUpdateSession() {
        updateAvailable = false
    }

    func checkForUpdates() {
        controller.checkForUpdates(nil)
    }
}
