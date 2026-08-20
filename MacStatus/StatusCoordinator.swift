import Combine
import Foundation

@MainActor
final class StatusCoordinator: ObservableObject {
    @Published private(set) var obsidian: ObsidianStatus?
    @Published private(set) var warp: WarpStatus?
    @Published private(set) var localAI: LocalAIStatus?
    @Published private(set) var errors: [IntegrationID: String] = [:]
    @Published private(set) var busyIntegrations: Set<IntegrationID> = []
    @Published private(set) var isRefreshing = false
    @Published private(set) var lastUpdated: Date?
    private var pollingStarted = false

    private let obsidianService: any ObsidianServicing
    private let warpService: any WarpServicing
    private let localAIService: any LocalAIServicing

    init(
        obsidianService: any ObsidianServicing = ObsidianService(),
        warpService: any WarpServicing = WarpService(),
        localAIService: any LocalAIServicing = LocalAIService()
    ) {
        self.obsidianService = obsidianService
        self.warpService = warpService
        self.localAIService = localAIService
    }

    var aggregateHealth: AggregateHealth {
        if isRefreshing || !busyIntegrations.isEmpty { return .working }
        if !errors.isEmpty { return .warning }
        if obsidian?.hasDrift == true || warp?.hasDrift == true || localAI?.isOffline == true { return .warning }
        return .healthy
    }

    var aggregateSymbol: String {
        switch aggregateHealth {
        case .healthy: "checkmark.circle"
        case .working: "arrow.triangle.2.circlepath"
        case .warning: "exclamationmark.triangle"
        }
    }

    func pollUntilCancelled() async {
        guard !pollingStarted else { return }
        pollingStarted = true
        defer { pollingStarted = false }
        await refresh()
        while !Task.isCancelled {
            do {
                try await Task.sleep(nanoseconds: 30_000_000_000)
            } catch {
                return
            }
            await refresh()
        }
    }

    func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        async let obsidianResult: Result<ObsidianStatus, Error> = Self.capture { try await self.obsidianService.status() }
        async let warpResult: Result<WarpStatus, Error> = Self.capture { try await self.warpService.status() }
        async let localAIResult: Result<LocalAIStatus, Error> = Self.capture { try await self.localAIService.status() }

        apply(await obsidianResult, for: .obsidian)
        apply(await warpResult, for: .warp)
        apply(await localAIResult, for: .localAI)
        lastUpdated = Date()
    }

    func setObsidianEnabled(_ enabled: Bool) async {
        await perform(.obsidian) { try await self.obsidianService.setEnabled(enabled) }
    }

    func setWarpConnected(_ connected: Bool) async {
        await perform(.warp) { try await self.warpService.setConnected(connected) }
    }

    func reauthenticateWarp() async {
        await perform(.warp) { try await self.warpService.reauthenticate() }
    }

    func loadCodingModel() async {
        await perform(.localAI) { try await self.localAIService.loadCodingModel() }
    }

    func unloadActiveModel() async {
        await perform(.localAI) { try await self.localAIService.unloadActiveModel() }
    }

    func setAutoIdle(_ enabled: Bool) async {
        await perform(.localAI) { try await self.localAIService.setAutoIdle(enabled: enabled) }
    }

    private func perform(_ integration: IntegrationID, action: @escaping @Sendable () async throws -> Void) async {
        guard !busyIntegrations.contains(integration) else { return }
        busyIntegrations.insert(integration)
        errors.removeValue(forKey: integration)
        defer { busyIntegrations.remove(integration) }
        do {
            try await action()
            await refresh()
        } catch {
            errors[integration] = error.localizedDescription
        }
    }

    private func apply(_ result: Result<ObsidianStatus, Error>, for integration: IntegrationID) {
        switch result {
        case .success(let status):
            obsidian = status
            errors.removeValue(forKey: integration)
        case .failure(let error):
            errors[integration] = error.localizedDescription
        }
    }

    private func apply(_ result: Result<WarpStatus, Error>, for integration: IntegrationID) {
        switch result {
        case .success(let status):
            warp = status
            errors.removeValue(forKey: integration)
        case .failure(let error):
            errors[integration] = error.localizedDescription
        }
    }

    private func apply(_ result: Result<LocalAIStatus, Error>, for integration: IntegrationID) {
        switch result {
        case .success(let status):
            localAI = status
            errors.removeValue(forKey: integration)
        case .failure(let error):
            errors[integration] = error.localizedDescription
        }
    }

    private nonisolated static func capture<T: Sendable>(_ operation: @escaping @Sendable () async throws -> T) async -> Result<T, Error> {
        do {
            return .success(try await operation())
        } catch {
            return .failure(error)
        }
    }
}
