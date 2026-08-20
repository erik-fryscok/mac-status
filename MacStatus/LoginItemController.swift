import Combine
import ServiceManagement

enum LoginItemState: Equatable {
    case enabled
    case disabled
    case requiresApproval
}

@MainActor
protocol LoginItemManaging {
    var state: LoginItemState { get }
    func register() throws
    func unregister() throws
    func openSettings()
}

@MainActor
final class SystemLoginItemManager: LoginItemManaging {
    var state: LoginItemState {
        switch SMAppService.mainApp.status {
        case .enabled: .enabled
        case .requiresApproval: .requiresApproval
        default: .disabled
        }
    }

    func register() throws {
        try SMAppService.mainApp.register()
    }

    func unregister() throws {
        try SMAppService.mainApp.unregister()
    }

    func openSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}

@MainActor
final class LoginItemController: ObservableObject {
    @Published private(set) var state: LoginItemState
    @Published private(set) var errorMessage: String?

    private let manager: any LoginItemManaging
    private let defaults: UserDefaults
    private let attemptKey = "didAttemptDefaultLaunchAtLoginRegistration"

    init(manager: (any LoginItemManaging)? = nil, defaults: UserDefaults = .standard) {
        let manager = manager ?? SystemLoginItemManager()
        self.manager = manager
        self.defaults = defaults
        self.state = manager.state
    }

    func enableByDefaultOnce() {
        refresh()
        guard !defaults.bool(forKey: attemptKey), state == .disabled else { return }
        defaults.set(true, forKey: attemptKey)
        setEnabled(true)
    }

    func setEnabled(_ enabled: Bool) {
        errorMessage = nil
        do {
            if enabled {
                try manager.register()
            } else {
                try manager.unregister()
            }
        } catch {
            errorMessage = error.localizedDescription
        }
        refresh()
    }

    func refresh() {
        state = manager.state
    }

    func openSettings() {
        manager.openSettings()
    }
}
