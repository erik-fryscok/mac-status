import SwiftUI

@main
struct MacStatusApp: App {
    @StateObject private var coordinator = StatusCoordinator()
    @StateObject private var loginItem = LoginItemController()

    var body: some Scene {
        MenuBarExtra {
            StatusPopoverView(coordinator: coordinator, loginItem: loginItem)
        } label: {
            Image(systemName: coordinator.aggregateSymbol)
                .symbolRenderingMode(.hierarchical)
                .task {
                    loginItem.enableByDefaultOnce()
                    await coordinator.pollUntilCancelled()
                }
        }
        .menuBarExtraStyle(.window)
    }
}
